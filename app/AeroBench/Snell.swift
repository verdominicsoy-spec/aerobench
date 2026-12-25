import AeroBenchKit
import AppKit
import SwiftUI

// The Snell look (the snell-look skill): a clear liquid glass that lives on
// top of whatever is there. Dark only. Frosted panels with a lit rim and a
// faint chromatic halo, glass cards inside them, capsule controls in white
// glass, bone text, SF Pro. No accent colour on chrome: sage marks only a
// selection or a done state, clay means act on this now. Things move like a
// liquid with mass; under Reduce Motion they fade. Data colours come from the
// halo's own bands.

extension Color {
    /// 0xRRGGBB with optional opacity, sRGB
    init(hex: UInt32, _ opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255, opacity: opacity)
    }

    /// rgba(r, g, b, a) exactly as written in CSS
    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double) {
        self.init(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: a)
    }
}

enum Snell {
    enum C {
        static let bg = Color(hex: 0x0B0B0D)  // the ground the glass sits on
        static let surface = Color(hex: 0x141416)  // a near-solid card, for long text and plots
        static let surfaceRaised = Color(hex: 0x1E1E21)
        static let inset = Color.white.opacity(0.05)  // a glass card inside a panel
        static let recess = Color.black.opacity(0.32)  // a field's capsule
        static let glassTinted = Color.black.opacity(0.78)  // glass under Reduce Transparency
        static let separator = Color.white.opacity(0.08)
        static let controlBorder = Color.white.opacity(0.55)  // Increase Contrast edges
        static let ink = Color(hex: 0xF2EEE4)  // bone
        static let inkSecondary = Color.white.opacity(0.6)
        static let inkTertiary = Color.white.opacity(0.5)
        static let sage = Color(hex: 0x96B77F)  // selection / done only
        static let sageInk = sage
        static let sageWash = Color(hex: 0x96B77F, 0.18)
        static let clay = Color(hex: 0xD97757)  // act on this now
        static let clayInk = clay
        static let clayWash = Color(hex: 0xD97757, 0.14)
        static let critical = Color(hex: 0xFF6B66)
        static let ochre = Color(hex: 0xFFE626)  // the halo's yellow: a mark, a favourite
        // Data series: bone, then the halo's bands
        static let chart1 = Color(hex: 0xF2EEE4)  // bone
        static let chart2 = Color(hex: 0x0DC7FF)  // cyan
        static let chart3 = Color(hex: 0xFF8C14)  // orange
        static let chart4 = Color(hex: 0x40EB59)  // green
        static let chart5 = Color(hex: 0xFF8C14)  // orange: a point that is not a result
        static let chart6 = Color(hex: 0x0DC7FF)  // cyan: the rules box, the pinned design
    }

    /// Chart series in order, for Swift Charts' foreground style scale
    static let series = [C.chart1, C.chart2, C.chart3, C.chart4, Color(hex: 0x3861FF), Color(hex: 0xFF2E33)]

    static let bone = C.ink
    static let sage = C.sage
    static let clay = C.clay
    static let panelRadius: CGFloat = 26, cardRadius: CGFloat = 16

    enum Space {
        static let s1: CGFloat = 4, s2: CGFloat = 8, s3: CGFloat = 12, s4: CGFloat = 16
        static let s5: CGFloat = 20, s6: CGFloat = 24, s8: CGFloat = 32, s12: CGFloat = 48
    }

    enum Radius {
        static let sm: CGFloat = 8, md: CGFloat = 12, lgIn: CGFloat = 16, lg: CGFloat = 20, xl: CGFloat = 26
    }

    /// Chromatic halo bands, outside in, with their insets
    static let halo: [(Color, CGFloat)] = [
        (Color(.sRGB, red: 1, green: 0.18, blue: 0.20), 0.4),
        (Color(.sRGB, red: 1, green: 0.55, blue: 0.08), 0.9),
        (Color(.sRGB, red: 1, green: 0.90, blue: 0.15), 1.4),
        (Color(.sRGB, red: 0.25, green: 0.92, blue: 0.35), 1.9),
        (Color(.sRGB, red: 0.05, green: 0.78, blue: 1), 2.4),
        (Color(.sRGB, red: 0.22, green: 0.38, blue: 1), 2.9),
    ]

    /// A spring, or a short ease-out with no overshoot under Reduce Motion
    static func spring(_ response: Double, _ damping: Double, reduce: Bool) -> Animation {
        reduce ? .easeOut(duration: 0.18) : .spring(response: response, dampingFraction: damping)
    }

    /// Appear: from scale 0.92 and clear on a spring; under Reduce Motion a fade
    static func appear(reduce: Bool) -> AnyTransition {
        reduce ? .opacity.animation(.easeOut(duration: 0.18))
            : .scale(scale: 0.92).combined(with: .opacity).animation(.spring(response: 0.4, dampingFraction: 0.74))
    }
}

extension View {
    /// Lit rim, lit from above; strength multiplies 0.34 / 0.08 / 0.14
    func snellRim<S: InsettableShape>(_ shape: S, strength: Double = 1) -> some View {
        overlay(shape.strokeBorder(LinearGradient(stops: [
            .init(color: .white.opacity(min(1, 0.34 * strength)), location: 0),
            .init(color: .white.opacity(min(1, 0.08 * strength)), location: 0.5),
            .init(color: .white.opacity(min(1, 0.14 * strength)), location: 1),
        ], startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false))
    }

    /// The faint rainbow where light bends at a glass edge: felt more than seen
    func snellHalo<S: InsettableShape>(_ shape: S, strength: Double = 0.6) -> some View {
        overlay(SnellHalo(shape: shape, strength: strength))
    }

    /// Panel shadow: black 0.25, radius 36, y 8
    func snellShadow() -> some View { shadow(color: .black.opacity(0.25), radius: 36, y: 8) }
}

struct SnellHalo<S: InsettableShape>: View {
    let shape: S
    var strength: Double = 0.6
    var body: some View {
        ZStack {
            ForEach(0..<Snell.halo.count, id: \.self) { i in
                shape.inset(by: Snell.halo[i].1).stroke(Snell.halo[i].0, lineWidth: 0.9)
            }
        }
        .blur(radius: 0.8)
        .opacity(strength)
        // SwiftUI angles start at 3 o'clock, clockwise: brightest top-right (315°) and bottom-left (135°)
        .mask(AngularGradient(stops: [
            .init(color: .black.opacity(0.575), location: 0),
            .init(color: .black.opacity(0.15), location: 0.125),
            .init(color: .black, location: 0.375),
            .init(color: .black.opacity(0.15), location: 0.625),
            .init(color: .black, location: 0.875),
            .init(color: .black.opacity(0.575), location: 1),
        ], center: .center))
        .allowsHitTesting(false)
    }
}

/// Frosted glass in a shape: Liquid Glass on macOS 26, a material before it, tinted black 0.22
/// (0.78 under Reduce Transparency), with the top sheen.
struct SnellGlass<S: Shape>: View {
    var shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        let tint = reduceTransparency ? 0.78 : 0.22
        ZStack {
            if #available(macOS 26, *) {
                Color.clear.glassEffect(.regular.tint(.black.opacity(tint)), in: shape)
            } else {
                shape.fill(.ultraThinMaterial)
                shape.fill(.black.opacity(tint))
            }
            shape.fill(LinearGradient(colors: [.white.opacity(0.10), .clear, .black.opacity(0.10)], startPoint: .top, endPoint: .bottom))
        }
    }
}

// MARK: window

/// Snell's frosted glass: Liquid Glass (NSGlassEffectView, regular) on macOS 26, a behind-window
/// HUD blur before it, tinted black 0.22 (0.78 under Reduce Transparency)
struct FrostedBackground: NSViewRepresentable {
    var cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.tintColor = NSColor.black.withAlphaComponent(reduceTransparency ? 0.78 : 0.22)
            glass.cornerRadius = cornerRadius
            return glass
        }
        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.appearance = NSAppearance(named: .darkAqua)
        blur.wantsLayer = true
        blur.layer?.cornerRadius = cornerRadius
        blur.layer?.cornerCurve = .continuous
        blur.layer?.masksToBounds = true
        return blur
    }

    func updateNSView(_ view: NSView, context: Context) {
        if #available(macOS 26, *), let glass = view as? NSGlassEffectView {
            glass.cornerRadius = cornerRadius
            glass.tintColor = NSColor.black.withAlphaComponent(reduceTransparency ? 0.78 : 0.22)
        } else { view.layer?.cornerRadius = cornerRadius }
    }
}

/// Makes the hosting window a sheet of glass: clear, with a see-through title bar, so the
/// frosted background is the only surface (the traffic lights float on it).
struct GlassWindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.styleMask.insert(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isOpaque = false
            window.backgroundColor = .clear
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

extension View {
    /// A window in Snell's glass: the frosted sheet with a little more body for reading, the top
    /// sheen, glass controls' own rims instead of the blue focus ring, dark only.
    func snellWindow() -> some View {
        self
            .foregroundStyle(Snell.bone)
            .tint(Snell.bone)
            .toggleStyle(SnellSwitchStyle())
            .focusEffectDisabled()
            .background {
                ZStack {
                    FrostedBackground(cornerRadius: 0)
                    Color.black.opacity(0.18)
                    LinearGradient(colors: [.white.opacity(0.08), .clear, .black.opacity(0.1)], startPoint: .top, endPoint: .bottom)
                }
                .ignoresSafeArea()
            }
            .background(GlassWindowChrome())
            .preferredColorScheme(.dark)
    }
}

/// Root of the main window's content (the window itself is `.snellWindow()`)
struct SnellRoot<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { content }
}

/// Snell's mark: a small glass bead
struct BeadMark: View {
    var size: CGFloat = 14

    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [.white.opacity(0.05), .white.opacity(0.32)], center: .center,
                                 startRadius: 0, endRadius: size / 2))
            .snellRim(Circle(), strength: 2)
            .overlay(Circle().fill(.white.opacity(0.85)).frame(width: size * 0.22, height: size * 0.22)
                .offset(x: -size * 0.17, y: -size * 0.17))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: cards

/// A glass card: white 0.05, radius 16, the rim at 0.7. Increase Contrast adds a border.
struct SnellCardBackground: View {
    var radius: CGFloat = Snell.cardRadius
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(.white.opacity(0.05))
            .snellRim(shape, strength: 0.7)
            .overlay { if contrast == .increased { shape.strokeBorder(Snell.C.controlBorder, lineWidth: 1) } }
            .allowsHitTesting(false)
    }
}

extension View {
    /// Content on a glass card, padded inside
    func snellPane(radius: CGFloat = Snell.cardRadius, padding: CGFloat = 16) -> some View {
        self.padding(padding).background(SnellCardBackground(radius: radius))
    }

    /// A working region (a form, a canvas, a 3D view) as a glass card: edge to edge and clipped,
    /// the form's own ground cleared so the glass shows.
    func snellRegion(radius: CGFloat = Snell.cardRadius) -> some View {
        self.frame(maxWidth: .infinity, maxHeight: .infinity)
            .scrollContentBackground(.hidden)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .background(SnellCardBackground(radius: radius))
            .padding(3)
    }
}

// MARK: console

/// Long machine output (the job log) on Snell's dark core, so it reads over anything
struct SnellConsole<Content: View>: View {
    var radius: CGFloat = Snell.cardRadius
    var padding = EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(Snell.bone)
            .buttonStyle(.plain)
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(.black.opacity(0.86)))
            .overlay {
                if contrast == .increased { shape.strokeBorder(Snell.C.controlBorder, lineWidth: 1) } else { Color.clear.snellRim(shape, strength: 0.7) }
            }
            .clipShape(shape)
    }
}

/// The console's meta line, faint
struct SnellConsoleMeta: View {
    var text: String
    var body: some View {
        Text(text).font(.system(size: 12, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.5))
            .lineLimit(1)
    }
}

// MARK: controls

/// Capsule buttons: `.glass` a soft glass pill, `.prominent` solid white with dark text (the one
/// thing to press), `.plain` Snell's quiet button, text that lights up on hover.
struct SnellButtonStyle: ButtonStyle {
    enum Kind { case glass, prominent, plain }
    var kind: Kind = .glass

    func makeBody(configuration: Configuration) -> some View { Styled(kind: kind, c: configuration) }

    private struct Styled: View {
        let kind: Kind
        let c: ButtonStyleConfiguration
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            let pressed = c.isPressed
            c.label
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(kind == .prominent ? Color.black.opacity(0.86) : Color.white.opacity(kind == .plain && !hovering ? 0.62 : 0.92))
                .padding(.horizontal, 12)
                .frame(minHeight: 28)
                .background {
                    switch kind {
                    case .prominent: Capsule().fill(.white.opacity(pressed ? 0.78 : 0.94))
                    case .glass: Capsule().fill(.white.opacity(pressed ? 0.2 : hovering ? 0.15 : 0.1)).snellRim(Capsule())
                    case .plain: Capsule().fill(.white.opacity(pressed ? 0.14 : hovering ? 0.08 : 0))
                    }
                }
                .overlay { if contrast == .increased && kind != .prominent { Capsule().strokeBorder(Snell.C.controlBorder, lineWidth: 1) } }
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(Capsule())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.15), value: hovering)
                .animation(.easeOut(duration: 0.1), value: pressed)
        }
    }
}

/// A round button with an icon (zoom, settings, delete); prominent is solid white
struct SnellIconButtonStyle: ButtonStyle {
    var prominent = false
    var size: CGFloat = 28

    func makeBody(configuration: Configuration) -> some View { Styled(prominent: prominent, size: size, c: configuration) }

    private struct Styled: View {
        let prominent: Bool
        let size: CGFloat
        let c: ButtonStyleConfiguration
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            c.label
                .labelStyle(.iconOnly)
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(prominent && isEnabled ? Color.black.opacity(0.86) : Color.white.opacity(hovering ? 0.95 : 0.7))
                .frame(width: size, height: size)
                .background {
                    if prominent && isEnabled { Circle().fill(.white.opacity(c.isPressed ? 0.78 : 0.94)) }
                    else { Circle().fill(.white.opacity(c.isPressed ? 0.18 : hovering ? 0.12 : 0.06)) }
                }
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Circle())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.15), value: hovering)
        }
    }
}

/// A switch in the glass: the whole row is the control; a dark track that fills white when on,
/// with a bead as its knob
struct SnellSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(c: configuration) }

    private struct Styled: View {
        let c: ToggleStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let on = c.isOn
            Button {
                withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.3, dampingFraction: 0.78)) { c.isOn.toggle() }
            } label: {
                HStack(spacing: 12) {
                    c.label
                        .font(.system(size: 14)).foregroundStyle(.white.opacity(0.92))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Capsule()
                        .fill(on ? Color.white.opacity(0.86) : Color.black.opacity(0.32))
                        .snellRim(Capsule(), strength: on ? 0.4 : 0.9)
                        .overlay(alignment: on ? .trailing : .leading) {
                            Circle().fill(on ? Color.black.opacity(0.78) : Color.white.opacity(0.82))
                                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                                .padding(3)
                        }
                        .frame(width: 40, height: 24)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1 : 0.4)
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(on ? "On" : "Off")
        }
    }
}

/// A mode you switch on and leave on (Measure, Section): a glass button that, while on, is the
/// lit pill of a chosen tab
struct SnellToggleButtonStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: { configuration.label }
            .buttonStyle(SnellButtonStyle())
            .overlay {
                if configuration.isOn {
                    Capsule().fill(.white.opacity(0.12)).snellRim(Capsule(), strength: 1.3).allowsHitTesting(false)
                }
            }
            .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

/// A tick for a row in a list or a grid: a small dark glass square with the lit rim that fills
/// white with a dark check when on, its label beside it
struct SnellCheckStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(c: configuration) }

    private struct Styled: View {
        let c: ToggleStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
            Button { c.isOn.toggle() } label: {
                HStack(spacing: 8) {
                    shape.fill(c.isOn ? Color.white.opacity(0.86) : Color.black.opacity(0.32))
                        .snellRim(shape, strength: c.isOn ? 0.4 : 0.9)
                        .overlay {
                            if c.isOn { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.black.opacity(0.78)) }
                        }
                        .frame(width: 16, height: 16)
                    c.label
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.12), value: c.isOn)
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(c.isOn ? "On" : "Off")
        }
    }
}

/// Tabs on a glass track; the chosen one is a lit pill that slides between them
struct SnellSegmented<T: Hashable>: View {
    var options: [(T, String)]
    @Binding var selection: T
    var fill = false  // stretch the tabs to the width they're given
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, label in
                let selected = value == selection
                Button {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.8)) { selection = value }
                } label: {
                    Text(label)
                        .font(.system(size: 13, weight: selected ? .semibold : .medium)).lineLimit(1)
                        .foregroundStyle(.white.opacity(selected ? 0.95 : 0.6))
                        .padding(.horizontal, 14)
                        .frame(maxWidth: fill ? .infinity : nil, minHeight: 28)
                        .background {
                            if selected {
                                Capsule().fill(.white.opacity(0.16))
                                    .snellRim(Capsule(), strength: 1.3)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(.black.opacity(0.28)))
        .snellRim(Capsule(), strength: 0.6)
        .overlay { if contrast == .increased { Capsule().strokeBorder(Snell.C.controlBorder, lineWidth: 1) } }
    }
}

/// A pop-up choice as a glass capsule showing the current value
struct SnellMenu<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        Menu {
            ForEach(options.indices, id: \.self) { i in
                let (value, title) = options[i]
                Button { selection = value } label: {
                    if value == selection { Label(title, systemImage: "checkmark") } else { Text(title) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(options.first { $0.0 == selection }?.1 ?? "")
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).opacity(0.6)
            }
        }
        .snellMenuStyle()
        .accessibilityLabel(label)
    }
}

extension View {
    /// A Menu dressed as a glass capsule
    func snellMenuStyle() -> some View {
        self.menuStyle(.button).buttonStyle(SnellButtonStyle()).menuIndicator(.hidden).fixedSize()
    }
}

// MARK: field row

/// The one dense field row: label left, a recessed number field, its unit.
/// An error outlines the field in critical and says the fix under it.
struct SnellFieldRow: View {
    var label: String
    var unit: String = ""
    @Binding var value: Double?
    var prompt: String? = nil
    var error: String? = nil
    var width: CGFloat = 112
    var check: ((Double) -> String?)? = nil
    private var optional = true
    @State private var typed: String?

    /// A field that may be cleared: empty is nil (the prompt shows).
    init(label: String, unit: String = "", value: Binding<Double?>, prompt: String? = nil, error: String? = nil,
         width: CGFloat = 112, check: ((Double) -> String?)? = nil) {
        self.label = label
        self.unit = unit
        self._value = value
        self.prompt = prompt
        self.error = error
        self.width = width
        self.check = check
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: Snell.Space.s1) {
            HStack(spacing: Snell.Space.s2) {
                Text(label).font(.system(size: 14)).foregroundStyle(.white.opacity(0.92)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Snell.Space.s2)
                SnellNumberInput(label: label, value: $value, digits: 6, prompt: prompt, check: check, problem: $typed,
                               outlined: error != nil, width: width, optional: optional)
                    .font(.system(size: 13))
                Text(unit).font(.system(size: 12, weight: .medium)).foregroundStyle(Snell.C.inkTertiary)
                    .frame(width: 40, alignment: .leading)
            }
            if let message = typed ?? error {
                Text(message).font(.system(size: 12, weight: .medium)).foregroundStyle(Snell.C.critical)
                    .padding(.trailing, 48)
            }
        }
        .padding(.vertical, (typed ?? error) == nil ? 0 : Snell.Space.s1)
    }
}

extension SnellFieldRow {
    /// A field that always holds a number: clearing it keeps the last one
    init(label: String, unit: String = "", value: Binding<Double>, error: String? = nil, width: CGFloat = 112,
         check: ((Double) -> String?)? = nil) {
        self.init(label: label, unit: unit,
                  value: Binding<Double?>(get: { value.wrappedValue }, set: { if let v = $0 { value.wrappedValue = v } }),
                  error: error, width: width, check: check)
        optional = false
    }
}

// MARK: number input

/// A number box that edits its own text and sets the value on Return or on leaving the box,
/// never while typing: a value the app limits or converts would otherwise be rewritten under
/// the caret (clear 15 to type 20 and a clamp puts a number back). Points for decimals in every
/// locale and no thousands separators, so "1,184" is refused instead of read as 1184. A cleared
/// box keeps the last number unless the value may be empty.
struct SnellNumberInput: View {
    var label: String
    @Binding var value: Double?
    var digits = 4
    var prompt: String? = nil
    /// Why a typed number cannot be used, or nil; the value is not set while it says so.
    var check: ((Double) -> String?)? = nil
    var problem: Binding<String?>? = nil
    var outlined = false
    var width: CGFloat = 90
    var optional = false
    /// After a typed number is set (Return or leaving the box).
    var onCommit: (() -> Void)? = nil

    @State private var text = ""
    @State private var local: String?
    @FocusState private var focused: Bool

    init(label: String, value: Binding<Double?>, digits: Int = 4, prompt: String? = nil, check: ((Double) -> String?)? = nil,
         problem: Binding<String?>? = nil, outlined: Bool = false, width: CGFloat = 90, optional: Bool = false,
         onCommit: (() -> Void)? = nil) {
        self.onCommit = onCommit
        self.label = label
        self._value = value
        self.digits = digits
        self.prompt = prompt
        self.check = check
        self.problem = problem
        self.outlined = outlined
        self.width = width
        self.optional = optional
    }

    static func format(_ v: Double, digits: Int) -> String { NumberText.format(v, digits: digits) }
    static func within(_ range: ClosedRange<Double>, _ unit: String = "") -> (Double) -> String? { NumberText.within(range, unit) }

    var body: some View {
        TextField(label, text: $text, prompt: prompt.map { Text($0) })
            .textFieldStyle(.plain).labelsHidden()
            .multilineTextAlignment(.trailing).monospacedDigit()
            .foregroundStyle(Snell.bone)
            .font(.system(size: 14))
            .padding(.horizontal, 14).frame(width: width, height: 30)
            .focusEffectDisabled()  // the 1.6 rim is the focus ring
            .background(Capsule().fill(.black.opacity(0.32)))
            .snellRim(Capsule(), strength: focused ? 1.6 : 0.8)
            .overlay {
                if outlined || local != nil { Capsule().strokeBorder(Snell.C.critical, lineWidth: 2) }
            }
            .animation(.easeOut(duration: 0.15), value: focused)
            .help(local ?? "")
            .focused($focused)
            .onSubmit(commit)
            .onChange(of: focused) { _, now in if !now { commit() } }
            .onExitCommand { show(value); say(nil) }
            .onAppear { show(value) }
            .onChange(of: value) { _, v in if !focused { show(v) } }
    }

    private func show(_ v: Double?) { text = v.map { Self.format($0, digits: digits) } ?? "" }

    private func say(_ message: String?) {
        local = message
        problem?.wrappedValue = message
    }

    private func commit() {
        switch NumberText.parse(text) {
        case .failure(let p):
            say(p.message)
        case .success(nil):
            say(nil)
            if optional { value = nil } else { show(value) }  // cleared: keep the last number
        case .success(let v?):
            if let message = check?(v) { say(message); return }
            say(nil)
            if v != value { value = v; onCommit?() }
            if !focused { show(value) }  // as the app keeps it (limited or rounded)
        }
    }
}

extension SnellNumberInput {
    /// For a value that always holds a number.
    init(label: String, value: Binding<Double>, digits: Int = 4, check: ((Double) -> String?)? = nil,
         problem: Binding<String?>? = nil, outlined: Bool = false, width: CGFloat = 90, onCommit: (() -> Void)? = nil) {
        self.init(label: label, value: Binding<Double?>(get: { value.wrappedValue }, set: { if let v = $0 { value.wrappedValue = v } }),
                  digits: digits, check: check, problem: problem, outlined: outlined, width: width, onCommit: onCommit)
    }
}


// MARK: sections and rows

/// A glass card with a small title above and an optional note below (Snell's GlintSection).
/// Rows inside sit 14 apart, padded 16 from the card's edge.
struct SnellSection<Rows: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var rows: Rows
    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder rows: () -> Rows) {
        self.title = title; self.footer = footer; self.rows = rows()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.55)).padding(.leading, 4)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 14) { rows }
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.92))
                .labeledContentStyle(SnellLabeledContentStyle())
                .toggleStyle(SnellSwitchStyle())  // settings apply at once
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SnellCardBackground())
            if let footer {
                Text(footer).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
        }
    }
}

/// Label left, its value or control right
struct SnellRow<Value: View>: View {
    var label: String
    @ViewBuilder var value: Value
    init(_ label: String, @ViewBuilder value: () -> Value) { self.label = label; self.value = value() }

    var body: some View {
        HStack(spacing: 12) {
            Text(label).foregroundStyle(.white.opacity(0.92))
            Spacer(minLength: 8)
            value.lineLimit(1).truncationMode(.middle)
        }
        .font(.system(size: 14))
    }
}

/// LabeledContent as a row: the label left, the value right in secondary ink
struct SnellLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label.foregroundStyle(.white.opacity(0.92))
            Spacer(minLength: 8)
            configuration.content.foregroundStyle(.white.opacity(0.6)).monospacedDigit()
        }
    }
}

// MARK: empty state

/// What's missing, left-aligned: a headline, one plain line and the action
struct SnellEmptyState<Actions: View>: View {
    var title: String
    var line: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: Snell.Space.s3) {
            Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(Snell.C.ink)
            Text(line).font(.system(size: 14)).foregroundStyle(Snell.C.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Snell.Space.s3) { actions }.padding(.top, Snell.Space.s1)
        }
        .frame(maxWidth: 440, alignment: .leading)
        .padding(Snell.Space.s8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

extension SnellEmptyState where Actions == EmptyView {
    init(title: String, line: String) { self.init(title: title, line: line) { EmptyView() } }
}

// MARK: undo

/// The target undo registrations hang off when the edit isn't an object's
final class SnellUndoTarget: NSObject { static let shared = SnellUndoTarget() }

extension Binding where Value: Equatable {
    /// The same binding, with every change registered for undo as `name`
    /// ("Undo Change Velocity"). Undoing goes back through this binding, so
    /// redo registers itself.
    func undoable(_ undo: UndoManager?, _ name: String) -> Binding<Value> {
        Binding(get: { wrappedValue }, set: { new in
            let old = wrappedValue
            guard new != old else { return }
            wrappedValue = new
            undo?.registerUndo(withTarget: SnellUndoTarget.shared) { _ in self.undoable(undo, name).wrappedValue = old }
            undo?.setActionName(name)
        })
    }
}
