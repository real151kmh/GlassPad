import SwiftUI

struct LayoutSettingsTab: View {
    @Bindable var store: GlassPadStore
    let showBanner: (String, Bool) -> Void

    @State private var newSpaceName = ""
    @State private var newSpaceSymbol = "square.grid.3x3"
    @State private var copyCurrentSpaceLayout = false

    private let spaceSymbols = [
        "person.crop.circle",
        "briefcase",
        "paintbrush",
        "gamecontroller",
        "terminal",
        "square.grid.3x3",
        "bolt",
    ]

    private var appearance: AppearanceSettings { store.preferences.appearance }

    var body: some View {
        Form {
            Section("Grid & Scrolling") {
                Picker(
                    "Scroll Mode",
                    selection: Binding(
                        get: { store.preferences.layoutMode },
                        set: { mode in store.updatePreferences { $0.layoutMode = mode } }
                    )
                ) {
                    ForEach(LayoutMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if store.preferences.layoutMode == .paged {
                    Toggle(
                        "Vertical scroll wheel steps pages",
                        isOn: Binding(
                            get: { store.preferences.verticalScrollSwitchesPages },
                            set: { v in store.updatePreferences { $0.verticalScrollSwitchesPages = v } }
                        )
                    )
                    Stepper(
                        "Rows per Page: \(appearance.gridRows)",
                        value: Binding(
                            get: { appearance.gridRows },
                            set: { v in store.updatePreferences { $0.appearance.gridRows = v } }
                        ),
                        in: 3...8
                    )
                }

                Picker(
                    "Columns",
                    selection: Binding(
                        get: { appearance.gridColumns },
                        set: { cols in store.updatePreferences { $0.appearance.gridColumns = cols } }
                    )
                ) {
                    Text("Auto-Fit").tag(0)
                    ForEach(4...10, id: \.self) { count in
                        Text("\(count) Columns").tag(count)
                    }
                }

                HStack {
                    Text("Icon Size")
                    Slider(
                        value: Binding(
                            get: { appearance.iconSize },
                            set: { v in store.updatePreferences { $0.appearance.iconSize = v } }
                        ),
                        in: 44...112
                    )
                    Text("\(Int(appearance.iconSize)) pt")
                        .monospacedDigit()
                        .frame(width: 54, alignment: .trailing)
                }

                HStack {
                    Text("Grid Spacing")
                    Slider(
                        value: Binding(
                            get: { appearance.gridSpacing },
                            set: { v in store.updatePreferences { $0.appearance.gridSpacing = v } }
                        ),
                        in: 8...32
                    )
                    Text("\(Int(appearance.gridSpacing)) pt")
                        .monospacedDigit()
                        .frame(width: 54, alignment: .trailing)
                }

                Picker(
                    "Sort Order",
                    selection: Binding(
                        get: { store.preferences.sortOrder },
                        set: { order in store.updatePreferences { $0.sortOrder = order } }
                    )
                ) {
                    ForEach(SortOrder.allCases) { order in
                        Text(order.displayName).tag(order)
                    }
                }
            }

            Section("Interface") {
                Toggle(
                    "Show category bar",
                    isOn: Binding(
                        get: { appearance.showCategoryBar },
                        set: { v in store.updatePreferences { $0.appearance.showCategoryBar = v } }
                    )
                )

                Toggle(
                    "Show running indicator dots",
                    isOn: Binding(
                        get: { appearance.showRunningIndicators },
                        set: { v in store.updatePreferences { $0.appearance.showRunningIndicators = v } }
                    )
                )

                Toggle(
                    "Show Quick Access bar",
                    isOn: Binding(
                        get: { appearance.showFavoritesShelf },
                        set: { v in store.updatePreferences { $0.appearance.showFavoritesShelf = v } }
                    )
                )

                if appearance.showFavoritesShelf {
                    Picker(
                        "Quick Access Source",
                        selection: Binding(
                            get: { appearance.quickAccessMode },
                            set: { mode in store.updatePreferences { $0.appearance.quickAccessMode = mode } }
                        )
                    ) {
                        ForEach(QuickAccessMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    Picker(
                        "Bar Position",
                        selection: Binding(
                            get: { appearance.favoritesShelfPosition },
                            set: { v in store.updatePreferences { $0.appearance.favoritesShelfPosition = v } }
                        )
                    ) {
                        ForEach(FavoritesShelfPosition.allCases) { pos in
                            Text(pos.displayName).tag(pos)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Toggle(
                    "Show \"New App\" dot on recent installs",
                    isOn: Binding(
                        get: { appearance.showNewAppBadges },
                        set: { v in store.updatePreferences { $0.appearance.showNewAppBadges = v } }
                    )
                )

                Toggle(
                    "Trackpad haptic feedback",
                    isOn: Binding(
                        get: { appearance.hapticFeedbackEnabled },
                        set: { v in store.updatePreferences { $0.appearance.hapticFeedbackEnabled = v } }
                    )
                )
            }

            Section("Spaces (\(store.spaces.count))") {
                ForEach(store.spaces) { space in
                    HStack(spacing: 10) {
                        Image(systemName: space.symbolName)
                            .foregroundStyle(space.id == store.activeSpaceID ? Color.accentColor : .secondary)
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(space.name)
                                    .font(.callout.weight(.medium))
                                if space.id == store.activeSpaceID {
                                    Text("Active")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Color.primary.opacity(0.10), in: Capsule())
                                }
                            }
                            Text("\(space.entries.count) items • \(space.displayRule.displayName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Picker("Auto-Switch", selection: displayRuleBinding(for: space)) {
                            Text("Manual").tag(SpaceRuleOption.manual)
                            Text("Built-in Display").tag(SpaceRuleOption.builtInOnly)
                            Text("External Monitor").tag(SpaceRuleOption.externalMonitorConnected)
                            if case .specificDisplay(let key) = space.displayRule {
                                Text("Display: \(key)").tag(SpaceRuleOption.specific(key))
                            }
                        }
                        .labelsHidden()
                        .frame(width: 145)

                        if space.id != store.activeSpaceID {
                            Button("Switch") {
                                store.switchToSpace(id: space.id)
                            }
                            .font(.caption)
                        }

                        Button(role: .destructive) {
                            store.deleteSpace(id: space.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .disabled(store.spaces.count <= 1)
                        .accessibilityLabel("Delete Space \(space.name)")
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Picker("Symbol", selection: $newSpaceSymbol) {
                            ForEach(spaceSymbols, id: \.self) { sym in
                                Image(systemName: sym).tag(sym)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 66)

                        TextField("", text: $newSpaceName, prompt: Text("New Space name (e.g. Work, Gaming)…"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)

                        Button("Add Space") {
                            if store.createSpace(
                                name: newSpaceName,
                                symbolName: newSpaceSymbol,
                                copyCurrentLayout: copyCurrentSpaceLayout
                            ) != nil {
                                newSpaceName = ""
                            }
                        }
                        .disabled(newSpaceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    Toggle("Copy current Space layout and folders", isOn: $copyCurrentSpaceLayout)
                        .font(.caption)
                }
                .padding(.top, 4)
            }

            Section("Organize") {
                HStack(spacing: 8) {
                    Button("Organize Intuitively") {
                        store.organizeActiveSpaceIntuitively()
                        showBanner("Organized active Space intuitively.", false)
                    }
                    Button("Sort A–Z") {
                        store.sortRootAlphabetically()
                        showBanner("Sorted active Space alphabetically.", false)
                    }
                    Button("Compact") {
                        store.compactLayout()
                        showBanner("Compacted active Space.", false)
                    }
                    Spacer()
                    Button("New Smart Folder…") {
                        store.showSmartFolderSheet = true
                    }
                    Button("Pin Item…") {
                        store.showPinItemSheet = true
                    }
                }
                .font(.caption)
            }
        }
        .formStyle(.grouped)
    }

    private enum SpaceRuleOption: Hashable {
        case manual
        case builtInOnly
        case externalMonitorConnected
        case specific(String)

        var rule: SpaceDisplayRule {
            switch self {
            case .manual: return .manual
            case .builtInOnly: return .builtInOnly
            case .externalMonitorConnected: return .externalMonitorConnected
            case .specific(let key): return .specificDisplay(displayKey: key)
            }
        }

        init(_ rule: SpaceDisplayRule) {
            switch rule {
            case .manual: self = .manual
            case .builtInOnly: self = .builtInOnly
            case .externalMonitorConnected: self = .externalMonitorConnected
            case .specificDisplay(let key): self = .specific(key)
            }
        }
    }

    private func displayRuleBinding(for space: LauncherSpace) -> Binding<SpaceRuleOption> {
        Binding(
            get: { SpaceRuleOption(space.displayRule) },
            set: { option in
                store.updateSpaceRule(id: space.id, rule: option.rule, themeProfileID: space.themeProfileID)
            }
        )
    }
}
