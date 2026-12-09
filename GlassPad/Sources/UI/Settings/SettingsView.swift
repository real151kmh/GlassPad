import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case appearance
    case layout
    case shortcuts
    case apps
    case advanced
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .layout: return "Layout"
        case .shortcuts: return "Shortcuts"
        case .apps: return "Apps"
        case .advanced: return "Advanced"
        case .about: return "About"
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "paintbrush"
        case .layout: return "square.grid.2x2"
        case .shortcuts: return "command"
        case .apps: return "square.stack.3d.up"
        case .advanced: return "slider.horizontal.3"
        case .about: return "info.circle"
        }
    }
}

/// Native macOS Settings window organized with a calm 7-tab sidebar and live side-by-side preview toggle.
struct SettingsView: View {
    @Bindable var store: GlassPadStore
    @Bindable var loginItemManager: LoginItemManager
    @Bindable var gestureEngine: GestureEngine
    let onOpenLauncher: @MainActor () -> Void
    let onCenterFloatingWindow: @MainActor () -> Void

    @State private var selectedTab: SettingsTab = .general
    @State private var statusBanner: (message: String, isError: Bool)?
    @State private var bannerTask: Task<Void, Never>?

    var body: some View {
        NavigationSplitView {
            List(SettingsTab.allCases, selection: $selectedTab) { tab in
                Label(tab.title, systemImage: tab.symbolName)
                    .tag(tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 196, max: 225)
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
    private func detailView(for tab: SettingsTab) -> some View {
        switch tab {
        case .general:
            GeneralSettingsTab(
                store: store,
                loginItemManager: loginItemManager,
                onCenterFloatingWindow: onCenterFloatingWindow,
                showBanner: postBanner
            )
        case .appearance:
            AppearanceSettingsTab(store: store, showBanner: postBanner)
        case .layout:
            LayoutSettingsTab(store: store, showBanner: postBanner)
        case .shortcuts:
            GesturesSettingsTab(store: store, gestureEngine: gestureEngine)
        case .apps:
            AppsSettingsTab(store: store, showBanner: postBanner)
        case .advanced:
            AdvancedSettingsTab(store: store, gestureEngine: gestureEngine, showBanner: postBanner)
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
