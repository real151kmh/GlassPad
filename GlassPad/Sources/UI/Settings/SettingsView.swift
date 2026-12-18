import SwiftUI

enum SettingsDestination: String, Hashable, Identifiable {
    // Simple
    case simpleBasics
    case simpleLook
    case simpleControls
    case simpleBattery

    // Advanced
    case advGeneral
    case advAppearance
    case advLayout
    case advGestures
    case advApps
    case advBattery
    case advBackup

    // Info
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .simpleBasics: return "Basics"
        case .simpleLook: return "Look"
        case .simpleControls: return "Controls"
        case .simpleBattery: return "Battery"
        case .advGeneral: return "General"
        case .advAppearance: return "Appearance"
        case .advLayout: return "Layout & Spaces"
        case .advGestures: return "Gestures & Shortcuts"
        case .advApps: return "Apps & Categories"
        case .advBattery: return "Battery & Performance"
        case .advBackup: return "Backup & Diagnostics"
        case .about: return "About"
        }
    }

    var symbolName: String {
        switch self {
        case .simpleBasics: return "slider.horizontal.2.square"
        case .simpleLook: return "paintbrush"
        case .simpleControls: return "hand.draw"
        case .simpleBattery: return "leaf"
        case .advGeneral: return "gearshape"
        case .advAppearance: return "paintpalette"
        case .advLayout: return "square.grid.2x2"
        case .advGestures: return "command"
        case .advApps: return "square.stack.3d.up"
        case .advBattery: return "bolt.batteryblock"
        case .advBackup: return "externaldrive"
        case .about: return "info.circle"
        }
    }

    static let simpleItems: [SettingsDestination] = [.simpleBasics, .simpleLook, .simpleControls, .simpleBattery]
    static let advancedItems: [SettingsDestination] = [.advGeneral, .advAppearance, .advLayout, .advGestures, .advApps, .advBattery, .advBackup]
}

enum SettingsMode: String, CaseIterable, Identifiable {
    case simple = "Simple"
    case advanced = "Advanced"

    var id: String { rawValue }
}

/// Native macOS Settings window with switchable Simple and Advanced sidebar modes and live side-by-side preview.
struct SettingsView: View {
    @Bindable var store: GlassPadStore
    @Bindable var loginItemManager: LoginItemManager
    @Bindable var gestureEngine: GestureEngine
    let powerState: PowerStateMonitor
    let onOpenLauncher: @MainActor () -> Void
    let onCenterFloatingWindow: @MainActor () -> Void
    let onOpenSetupWizard: @MainActor () -> Void

    @AppStorage("glasspad.settingsMode") private var settingsMode: SettingsMode = .simple
    @State private var selectedTab: SettingsDestination = .simpleBasics
    @State private var statusBanner: (message: String, isError: Bool)?
    @State private var bannerTask: Task<Void, Never>?

    static func mappedDestination(from current: SettingsDestination, to mode: SettingsMode) -> SettingsDestination {
        switch mode {
        case .simple:
            switch current {
            case .simpleBasics, .simpleLook, .simpleControls, .simpleBattery, .about:
                return current
            case .advGeneral, .advBackup:
                return .simpleBasics
            case .advAppearance, .advLayout, .advApps:
                return .simpleLook
            case .advGestures:
                return .simpleControls
            case .advBattery:
                return .simpleBattery
            }
        case .advanced:
            switch current {
            case .advGeneral, .advAppearance, .advLayout, .advGestures, .advApps, .advBattery, .advBackup, .about:
                return current
            case .simpleBasics:
                return .advGeneral
            case .simpleLook:
                return .advAppearance
            case .simpleControls:
                return .advGestures
            case .simpleBattery:
                return .advBattery
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selectedTab) {
                if settingsMode == .simple {
                    Section {
                        ForEach(SettingsDestination.simpleItems) { item in
                            Label(item.title, systemImage: item.symbolName)
                                .tag(item)
                        }
                    }
                } else {
                    Section {
                        ForEach(SettingsDestination.advancedItems) { item in
                            Label(item.title, systemImage: item.symbolName)
                                .tag(item)
                        }
                    }
                }

                Section {
                    Label(SettingsDestination.about.title, systemImage: SettingsDestination.about.symbolName)
                        .tag(SettingsDestination.about)
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 8) {
                    Picker("Settings Mode", selection: $settingsMode) {
                        ForEach(SettingsMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 4)

                    Divider()
                }
                .background(.bar)
            }
            .navigationSplitViewColumnWidth(min: 188, ideal: 204, max: 224)
            .onAppear {
                selectedTab = Self.mappedDestination(from: selectedTab, to: settingsMode)
            }
            .onChange(of: settingsMode) { _, newMode in
                selectedTab = Self.mappedDestination(from: selectedTab, to: newMode)
            }
        } detail: {
            VStack(spacing: 0) {
                if let banner = statusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(banner.isError ? .red : .secondary)
                        Text(banner.message)
                            .font(.callout)
                        Spacer()
                        Button {
                            bannerTask?.cancel()
                            statusBanner = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background((banner.isError ? Color.red : Color.primary).opacity(banner.isError ? 0.12 : 0.06))
                }

                detailView(for: selectedTab)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .disclosureGroupStyle(FullRowDisclosureGroupStyle())
            }
            .navigationTitle(selectedTab.title)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(selectedTab.title)
                        .font(.headline)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                ToolbarItem(placement: .primaryAction) {
                    Button {
                        onOpenLauncher()
                    } label: {
                        Label(
                            store.isVisible ? "Hide GlassPad" : "Open GlassPad",
                            systemImage: "square.grid.3x3"
                        )
                    }
                    .help(store.isVisible ? "Hide GlassPad preview" : "Show GlassPad behind Settings for live preview")
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    private func postBanner(_ message: String, isError: Bool) {
        statusBanner = (message, isError)
        bannerTask?.cancel()
        bannerTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.8))
            guard !Task.isCancelled else { return }
            statusBanner = nil
        }
    }

    @ViewBuilder
    private func detailView(for tab: SettingsDestination) -> some View {
        switch tab {
        case .simpleBasics:
            SimpleBasicsSettingsTab(
                store: store,
                loginItemManager: loginItemManager,
                onOpenSetupWizard: onOpenSetupWizard,
                showBanner: postBanner
            )
        case .simpleLook:
            SimpleLookSettingsTab(store: store, showBanner: postBanner)
        case .simpleControls:
            SimpleControlsSettingsTab(store: store, gestureEngine: gestureEngine)
        case .simpleBattery:
            SimpleBatterySettingsTab(store: store, powerState: powerState)
        case .advGeneral:
            GeneralSettingsTab(
                store: store,
                loginItemManager: loginItemManager,
                onCenterFloatingWindow: onCenterFloatingWindow,
                showBanner: postBanner
            )
        case .advAppearance:
            AppearanceSettingsTab(store: store, showBanner: postBanner)
        case .advLayout:
            LayoutSettingsTab(store: store, showBanner: postBanner)
        case .advGestures:
            GesturesSettingsTab(store: store, gestureEngine: gestureEngine)
        case .advApps:
            AppsSettingsTab(store: store, showBanner: postBanner)
        case .advBattery:
            PowerSettingsTab(store: store, powerState: powerState, showBanner: postBanner)
        case .advBackup:
            AdvancedSettingsTab(
                store: store,
                gestureEngine: gestureEngine,
                onOpenSetupWizard: onOpenSetupWizard,
                showBanner: postBanner
            )
        case .about:
            AboutSettingsTab(store: store)
        }
    }
}

/// Makes the entire disclosure row (chevron, label text, and trailing empty space) clickable with clean hover feedback.
struct FullRowDisclosureGroupStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            FullRowDisclosureHeader(
                isExpanded: configuration.isExpanded,
                onToggle: {
                    withAnimation(.easeOut(duration: 0.16)) {
                        configuration.isExpanded.toggle()
                    }
                }
            ) {
                configuration.label
            }

            if configuration.isExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    configuration.content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
                .padding(.bottom, 2)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct FullRowDisclosureHeader<Label: View>: View {
    let isExpanded: Bool
    let onToggle: () -> Void
    @ViewBuilder let label: () -> Label

    @State private var isHovered = false

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 12, height: 12)

                label()
                    .foregroundStyle(.primary)

                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityAddTraits(.isButton)
    }
}
