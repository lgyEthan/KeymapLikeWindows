import SwiftUI

struct PresetSlotTile: View {
    let slot: Mode
    let preset: KeyboardPreset
    let keycaps: ExternalKeyboardOrder
    let active: Bool
    let apply: () -> Void
    let edit: () -> Void

    private let shape = RoundedRectangle(cornerRadius: 10)

    private var layoutTitle: String {
        switch preset.layout {
        case .unassigned: return preset.overrides.isEmpty ? "Home / End" : "Custom keys"
        case .automatic: return "Preset-GL"
        case .permutation(let permutation): return permutation.cardTitle
        }
    }

    var body: some View {
        Button(action: preset.isConfigured ? apply : edit) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) {
                    Text(slot.slotLetter).font(.system(.caption, design: .monospaced, weight: .bold))
                    if active {
                        Image(systemName: "checkmark").font(.caption2.weight(.semibold))
                    }
                    Spacer()
                }
                Group {
                    if preset.hasBaseModifiers {
                        ModifierSymbols(keycaps: keycaps) { input in
                            preset.modifierPermutation?.output(for: input) ?? preset.order?.glOutput(for: input) ?? input
                        }
                    } else if preset.isConfigured {
                        Image(systemName: "keyboard")
                    } else {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 19, weight: .medium))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 25)
                Text(preset.isConfigured ? layoutTitle : "Add layout")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            .foregroundStyle(active ? Color.white : Color.primary)
            .padding(9)
            .frame(maxWidth: .infinity)
            .background(active ? profileAccent : Color.primary.opacity(preset.isConfigured ? 0.055 : 0.025), in: shape)
            .overlay {
                if !active {
                    shape.strokeBorder(.primary.opacity(preset.isConfigured ? 0.13 : 0.24),
                                       style: StrokeStyle(lineWidth: 1, dash: preset.isConfigured ? [] : [4, 3]))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(preset.isConfigured ? "Apply \(slot.title)" : "Choose a layout for \(slot.title)")
        .accessibilityLabel(preset.isConfigured ? "Apply \(slot.title)" : "Add layout to \(slot.title)")
        .accessibilityValue(preset.isConfigured ? layoutTitle : "Empty")
        .accessibilityAddTraits(active ? .isSelected : [])
        .overlay(alignment: .topTrailing) {
            if preset.isConfigured {
                Button(action: edit) {
                    Image(systemName: "pencil")
                        .font(.caption.weight(.medium))
                        .frame(width: 26, height: 24)
                        .background(.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(active ? Color.white : Color.primary)
                .padding(4)
                .help("Change layout for \(slot.title)")
                .accessibilityLabel("Change layout for \(slot.title)")
            }
        }
    }
}

private struct ModifierSymbols: View {
    let keycaps: ExternalKeyboardOrder
    let output: (PresetKey) -> PresetKey

    var body: some View {
        HStack(spacing: 4) {
            ForEach(keycaps.previewInputs, id: \.self) { input in
                Text(output(input).symbol)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 22, height: 22)
                    .background(.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .accessibilityHidden(true)
    }
}

struct PresetLayoutEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: AppModel
    let slot: Mode
    private let original: PresetLayout
    private let glOrder: ExternalKeyboardOrder
    private let hasOverrides: Bool
    @State private var selection: PresetLayout
    @State private var keycaps: ExternalKeyboardOrder
    @State private var attempted = false

    init(model: AppModel, slot: Mode, options: Options) {
        self.model = model
        self.slot = slot
        let preset = options.preset(for: slot)
        original = preset.layout
        hasOverrides = !preset.overrides.isEmpty
        glOrder = preset.order ?? options.keyboardOrder
        _selection = State(initialValue: preset.layout)
        _keycaps = State(initialValue: preset.order ?? options.keyboardOrder)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Choose a layout for \(slot.title)")
                .font(.title2.weight(.semibold))

            ModifierLayoutPicker(selection: $selection, keycaps: $keycaps, glOrder: glOrder)
            if hasOverrides {
                Text("Your keyboard-specific overrides apply to these base mappings.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if attempted && model.notice?.kind == .warning, let notice = model.notice {
                Label(notice.text, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }

            Divider()
            HStack {
                if slot == .presetA && original != .unassigned {
                    Button("Clear layout") { commit(.unassigned) }
                }
                Spacer()
                if model.working { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel) { dismiss() }
                    .foregroundStyle(.primary)
                Button("Use in \(slot.slotLetter)") { commit(selection) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == .unassigned)
            }
        }
        .disabled(model.working)
        .interactiveDismissDisabled(model.working)
        .tint(profileAccent)
        .accentColor(profileAccent)
        .padding(20)
        .frame(width: 500)
    }

    private func commit(_ layout: PresetLayout) {
        attempted = true
        model.assignLayout(layout, to: slot) { dismiss() }
    }
}

private struct ModifierLayoutPicker: View {
    @Binding var selection: PresetLayout
    @Binding var keycaps: ExternalKeyboardOrder
    let glOrder: ExternalKeyboardOrder

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                selection = .automatic(glOrder)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Preset-GL").font(.headline)
                        Spacer()
                        if selection == .automatic(glOrder) { Image(systemName: "checkmark.circle.fill") }
                    }
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 2) {
                        adaptiveRow(glOrder == .mac ? "MacBook & external" : "MacBook", order: .mac)
                        if glOrder == .pc {
                            adaptiveRow("External left", order: .pc)
                            adaptiveRow("External right", order: .pc, right: true)
                        }
                    }
                    .font(.caption)
                }
                .padding(9)
                .background(profileAccent.opacity(selection == .automatic(glOrder) ? 0.12 : 0.04),
                            in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(
                    profileAccent.opacity(selection == .automatic(glOrder) ? 1 : 0.4)))
                .contentShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selection == .automatic(glOrder) ? .isSelected : [])
            HStack {
                Text("Fixed layouts · both sides")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Picker("Keycap labels", selection: $keycaps) {
                    Text("PC").tag(ExternalKeyboardOrder.pc)
                    Text("Mac").tag(ExternalKeyboardOrder.mac)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 110)
                .help("Show the physical labels and positions for your keyboard.")
            }
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(ModifierPermutation.allCases, id: \.self) { permutation in
                    let selected = selection == .permutation(permutation)
                    let title = permutation.cardTitle
                    Button {
                        selection = .permutation(permutation)
                    } label: {
                        ModifierLayoutCard(permutation: permutation, keycaps: keycaps, title: title,
                                           selected: selected)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(title)
                    .accessibilityValue(accessibleMapping(for: permutation))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func adaptiveRow(_ label: String, order: ExternalKeyboardOrder, right: Bool = false) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            ForEach(order.previewInputs, id: \.self) { key in
                Text("\(order.capTitle(for: key)) → \(order.glOutput(for: key, right: right).symbol)")
            }
        }
    }

    private func accessibleMapping(for permutation: ModifierPermutation) -> String {
        keycaps.previewInputs.map { input in
            "\(keycaps.capTitle(for: input)) sends \(permutation.output(for: input).rawValue)"
        }.joined(separator: ", ")
    }
}

private struct ModifierLayoutCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let permutation: ModifierPermutation
    let keycaps: ExternalKeyboardOrder
    let title: String
    let selected: Bool

    private var keyColor: Color {
        colorScheme == .dark ? Color(red: 0.55, green: 0.74, blue: 1) : profileAccent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 3) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(selected ? keyColor : Color.primary)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(keyColor)
                }
            }
            HStack(spacing: 4) {
                ForEach(keycaps.previewInputs, id: \.self) { input in
                    let output = permutation.output(for: input)
                    let changed = input != output
                    VStack(spacing: 3) {
                        Text(keycaps.capTitle(for: input))
                            .font(.caption2.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 22)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                        Image(systemName: "arrow.down")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.secondary)
                        VStack(spacing: 0) {
                            Text(output.symbol).font(.system(size: 14, weight: .medium))
                            Text(ExternalKeyboardOrder.mac.capTitle(for: output)).font(.caption2)
                        }
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .foregroundStyle(changed ? keyColor : Color.primary)
                        .background(changed ? profileAccent.opacity(0.11) : Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 5))
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(selected ? profileAccent.opacity(0.09) : Color.primary.opacity(0.025),
                    in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? profileAccent : Color.primary.opacity(0.13), lineWidth: selected ? 1.5 : 1))
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

private extension ModifierPermutation {
    var cardTitle: String {
        switch self {
        case .identity: return "Original keys"
        case .swapControlOption: return "Ctrl ↔ Option"
        case .swapControlCommand: return "Ctrl ↔ Cmd"
        case .swapOptionCommand: return "Option ↔ Cmd"
        case .forwardCycle: return "Cycle via Option"
        case .reverseCycle: return "Cycle via Cmd"
        }
    }
}

private extension ExternalKeyboardOrder {
    var previewInputs: [PresetKey] {
        self == .pc ? [.control, .command, .option] : [.control, .option, .command]
    }

    func capTitle(for key: PresetKey) -> String {
        switch key {
        case .control: return "Ctrl"
        case .option: return self == .pc ? "Alt" : "Opt"
        case .command: return self == .pc ? "Win" : "Cmd"
        case .home, .end: return key.rawValue
        }
    }
}

private extension PresetKey {
    var symbol: String {
        switch self {
        case .control: return "⌃"
        case .option: return "⌥"
        case .command: return "⌘"
        case .home, .end: return rawValue
        }
    }
}
