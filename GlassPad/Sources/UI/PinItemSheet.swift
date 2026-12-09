import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Sheet for pinning a Finder Folder, File, or Apple Shortcut directly onto the active Space grid.
struct PinItemSheet: View {
    let store: GlassPadStore
    let onDismiss: () -> Void

    @State private var selectedKind: PinnedItemKind = .folder
    @State private var title: String = ""
    @State private var targetPath: String = ""
    @State private var shortcutName: String = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "pin.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                Text("Pin Folder, File, or Shortcut")
                    .font(.title3.weight(.semibold))
                Spacer()
            }

            Picker("Item Type", selection: $selectedKind) {
                ForEach(PinnedItemKind.allCases) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 10) {
                if selectedKind == .shortcut {
                    TextField("Shortcut Name (exact name in Shortcuts app)", text: $shortcutName)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: shortcutName) { _, newValue in
                            if title.isEmpty {
                                title = newValue
                            }
                        }
                } else {
                    HStack {
                        TextField(selectedKind == .folder ? "Folder Path" : "File Path", text: $targetPath)
                            .textFieldStyle(.roundedBorder)
                        Button("Choose…") {
                            chooseFinderItem()
                        }
                    }
                }

                TextField("Display Label", text: $title)
                    .textFieldStyle(.roundedBorder)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Pin to Grid") {
                    pinNow()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(!canSubmit)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private var canSubmit: Bool {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return false }
        if selectedKind == .shortcut {
            return !shortcutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } else {
            return !targetPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func chooseFinderItem() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = selectedKind == .file
        panel.canChooseDirectories = selectedKind == .folder
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = true
        panel.prompt = "Pin to GlassPad"
        if panel.runModal() == .OK, let url = panel.url {
            targetPath = url.path
            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                title = url.lastPathComponent
            }
        }
    }

    private func pinNow() {
        errorMessage = nil
        do {
            let finalTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if selectedKind == .shortcut {
                _ = try store.addPinnedItem(
                    kind: .shortcut,
                    title: finalTitle,
                    shortcutName: shortcutName.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            } else {
                _ = try store.addPinnedItem(
                    kind: selectedKind,
                    title: finalTitle,
                    targetPath: targetPath.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
            onDismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
