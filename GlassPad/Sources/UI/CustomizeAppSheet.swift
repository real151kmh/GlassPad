import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Non-destructive editor for an app's GlassPad display name, search aliases, and custom icon override.
struct CustomizeAppSheet: View {
    let app: AppItem
    let store: GlassPadStore
    let onDismiss: () -> Void

    @State private var customName: String = ""
    @State private var aliasesText: String = ""
    @State private var symbolName: String = "app"
    @State private var symbolColor: Color = .white
    @State private var bgColor: Color = CodableColor.neutralGraphite.swiftUIColor
    @State private var isDropTargeted = false
    @State private var errorMessage: String?

    private let symbolPresets = [
        "app", "terminal.fill", "hammer.fill", "paintbrush.fill", "gamecontroller.fill",
        "music.note", "doc.text.fill", "globe", "bolt.fill", "folder.fill", "star.fill", "cpu"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                AsyncAppIconView(app: app, store: store, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Customize \(app.displayTitle)")
                        .font(.title3.weight(.semibold))
                    Text("Changes are stored strictly inside GlassPad and never modify the .app bundle.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text("Display Name & Search Aliases")
                    .font(.headline)

                TextField("Custom display name (leave blank for original)", text: $customName)
                    .textFieldStyle(.roundedBorder)

                TextField("Search aliases, comma-separated (e.g. browser, web, dev)", text: $aliasesText)
                    .textFieldStyle(.roundedBorder)
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                Text("Custom Icon Override")
                    .font(.headline)

                // Drag & drop custom PNG/ICNS target
                HStack(spacing: 12) {
                    VStack(spacing: 4) {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 22))
                            .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
                        Text("Drop .png / .icns / .jpg here")
                            .font(.callout.weight(.medium))
                        Text("or choose a file from Finder")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isDropTargeted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isDropTargeted ? Color.accentColor : Color.primary.opacity(0.16),
                                style: StrokeStyle(lineWidth: 1.2, dash: [6, 4])
                            )
                    )
                    .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                        handleDrop(providers: providers)
                    }

                    Button("Choose Image…") {
                        pickIconFile()
                    }
                }

                // SF Symbol squircle generator
                HStack(spacing: 8) {
                    ForEach(symbolPresets, id: \.self) { sym in
                        Button {
                            symbolName = sym
                        } label: {
                            Image(systemName: sym)
                                .font(.system(size: 14))
                                .frame(width: 28, height: 28)
                                .background(
                                    RoundedRectangle(cornerRadius: 7)
                                        .fill(symbolName == sym ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.07))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 12) {
                    ColorPicker("Symbol", selection: $symbolColor, supportsOpacity: false)
                    ColorPicker("Tile", selection: $bgColor, supportsOpacity: false)
                    Spacer()
                    Button("Apply SF Symbol Icon") {
                        let overrideIcon = CustomIconOverride.sfSymbol(
                            name: symbolName,
                            symbolColor: toCodableColor(symbolColor),
                            backgroundColor: toCodableColor(bgColor)
                        )
                        store.setCustomIcon(overrideIcon, for: app.id)
                    }
                }
                .font(.callout)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Divider()

            HStack {
                Button("Reset to Original", role: .destructive) {
                    store.resetCustomization(for: app.id)
                    customName = ""
                    aliasesText = ""
                }

                Spacer()

                Button("Cancel", action: onDismiss)
                    .keyboardShortcut(.cancelAction)

                Button("Save Changes") {
                    let aliases = aliasesText
                        .split(separator: ",")
                        .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    store.updateCustomization(for: app.id, displayName: customName, aliases: aliases)
                    onDismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 530)
        .onAppear {
            customName = store.appCustomizations[app.id]?.customDisplayName ?? ""
            aliasesText = (store.appCustomizations[app.id]?.aliases ?? []).joined(separator: ", ")
        }
    }

    private func pickIconFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .icns, .jpeg, .tiff]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importIconURL(url)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            guard let data = item as? Data,
                  let url = URL(dataRepresentation: data, relativeTo: nil) else {
                return
            }
            Task { @MainActor in
                importIconURL(url)
            }
        }
        return true
    }

    private func importIconURL(_ url: URL) {
        errorMessage = nil
        let appID = app.id
        Task {
            do {
                let overrideIcon = try await store.iconCacheService.importCustomIcon(from: url, forAppID: appID)
                store.setCustomIcon(overrideIcon, for: appID)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func toCodableColor(_ color: Color) -> CodableColor {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .systemBlue
        return CodableColor(
            red: Double(ns.redComponent),
            green: Double(ns.greenComponent),
            blue: Double(ns.blueComponent)
        )
    }
}
