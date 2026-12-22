import SwiftUI

/// CapCat's visual language: warm orange on white, red reserved for recording.
enum Brand {
    /// Main orange (#FF7A1A).
    static let primary = Color(red: 1.0, green: 0.478, blue: 0.102)
    /// Lighter amber used for highlights and the gradient start (#FFA733).
    static let secondary = Color(red: 1.0, green: 0.655, blue: 0.2)
    static let recording = Color.red

    static let gradient = LinearGradient(
        colors: [Color(red: 1.0, green: 0.62, blue: 0.18), Color(red: 1.0, green: 0.40, blue: 0.08)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

/// Bright white canvas with soft orange glows, so glass panels read clearly.
struct AmbientBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        ZStack {
            dark ? Color(nsColor: .windowBackgroundColor) : Color.white
            MeshGradient(
                width: 3,
                height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [0.6, 0.45], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1]
                ],
                colors: [
                    Brand.secondary.opacity(dark ? 0.22 : 0.18), Brand.primary.opacity(dark ? 0.08 : 0.06), .clear,
                    Brand.secondary.opacity(dark ? 0.06 : 0.05), .clear, Brand.primary.opacity(dark ? 0.08 : 0.06),
                    .clear, Brand.secondary.opacity(dark ? 0.05 : 0.05), Brand.primary.opacity(dark ? 0.16 : 0.12)
                ]
            )
        }
        .ignoresSafeArea()
    }
}

/// Renders a shortcut as individual keycaps: ⌥ ⇧ 1
struct KeyCaps: View {
    enum Style {
        case regular
        /// For use on the brand gradient.
        case onAccent
    }

    let symbols: [String]?
    var style: Style = .regular
    var size: CGFloat = 11

    init(combo: KeyCombo?, style: Style = .regular, size: CGFloat = 11) {
        symbols = combo?.keySymbols
        self.style = style
        self.size = size
    }

    init(symbols: [String], style: Style = .regular, size: CGFloat = 11) {
        self.symbols = symbols
        self.style = style
        self.size = size
    }

    var body: some View {
        if let symbols, !symbols.isEmpty {
            HStack(spacing: 3) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.system(size: size, weight: .semibold, design: .rounded))
                        .frame(minWidth: size * 1.8, minHeight: size * 1.8)
                        .padding(.horizontal, symbol.count > 1 ? 4 : 0)
                        .foregroundStyle(style == .onAccent ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                        .background {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(style == .onAccent ? AnyShapeStyle(.white.opacity(0.18)) : AnyShapeStyle(.quaternary.opacity(0.8)))
                                .shadow(color: .black.opacity(0.12), radius: 0, y: 1)
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 5)
                                .strokeBorder(style == .onAccent ? Color.white.opacity(0.25) : Color.primary.opacity(0.08), lineWidth: 0.5)
                        }
                }
            }
        } else {
            // No shortcut: show nothing.
            EmptyView()
        }
    }
}

extension KeyCombo {
    /// Each modifier and the key as separate symbols, in standard macOS order.
    var keySymbols: [String] {
        modifierSymbols.map { String($0) } + [keyName]
    }
}

/// The real shortcut for an action, or a "Need setting" tag when it has none
/// (never set, or macOS refused it because another app/the system already uses it).
struct ActionShortcut: View {
    let action: HotKeyAction
    var style: KeyCaps.Style = .regular
    var size: CGFloat = 11

    var body: some View {
        if let combo = HotKeyManager.shared.workingCombo(for: action) {
            KeyCaps(combo: combo, style: style, size: size)
        } else {
            Text(L("ต้องตั้งค่า", "Need setting"))
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(style == .onAccent ? AnyShapeStyle(.white) : AnyShapeStyle(Brand.primary))
                .padding(.horizontal, 6)
                .frame(minHeight: size * 1.8)
                .background {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
                        .foregroundStyle(style == .onAccent ? AnyShapeStyle(.white.opacity(0.6)) : AnyShapeStyle(Brand.primary.opacity(0.6)))
                }
                .help(L("ยังไม่มีปุ่มลัดที่ใช้ได้ ตั้งได้ที่ Settings › ปุ่มลัด", "No working shortcut. Set one in Settings › Shortcuts"))
        }
    }
}

/// Small uppercase-style section label.
struct SectionLabel: View {
    let title: String
    var trailing: String?

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

/// Button label with its shortcut shown as keycaps, e.g. "Save ⌘ S".
struct ShortcutLabel: View {
    let title: String
    var systemImage: String?
    let keys: [String]
    /// Use white keycaps on prominent (accent-filled) buttons.
    var onAccent = false

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage { Image(systemName: systemImage) }
            Text(title)
            if !keys.isEmpty {
                KeyCaps(symbols: keys, style: onAccent ? .onAccent : .regular, size: 9.5)
            }
        }
    }
}

/// Segmented choice styled in the brand orange (system segmented controls follow the macOS accent).
struct ChipPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let isSelected = selection == option.value
                Button {
                    withAnimation(.snappy(duration: 0.15)) { selection = option.value }
                } label: {
                    Text(option.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background {
                            if isSelected { Capsule().fill(Brand.gradient) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .fixedSize()
    }
}

// MARK: - macOS 15 fallbacks

extension View {
    /// Liquid Glass on macOS 26 and later; the classic translucent material before that.
    @ViewBuilder
    func glassPanel(tint: Color? = nil, interactive: Bool = false, in shape: some InsettableShape) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            background(tint ?? .clear, in: shape)
                .background(.regularMaterial, in: shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5).allowsHitTesting(false) }
        }
    }

    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }

    /// Lets a drag carry every selected file. Before macOS 26 a drag carries one file;
    /// `FileBrowser.drop` still moves the whole selection when it lands inside CapCat.
    @ViewBuilder
    func fileDragContainer(selection: [URL]) -> some View {
        if #available(macOS 26, *) {
            dragContainer(for: URL.self, itemID: \.self) { urls in urls }
                .dragContainerSelection(selection)
                .dragPreviewsFormation(.stack)
        } else {
            self
        }
    }

    @ViewBuilder
    func draggableFile(_ url: URL) -> some View {
        if #available(macOS 26, *) {
            draggable(containerItemID: url)
        } else {
            draggable(url)
        }
    }
}
