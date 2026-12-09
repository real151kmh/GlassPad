import AppKit
import SwiftUI

struct AppsSettingsTab: View {
    enum SectionChoice: String, CaseIterable, Identifiable {
        case hidden = "Hidden Apps"
        case categories = "Categories"
        case folders = "Scan Folders"

        var id: String { rawValue }
    }

    @Bindable var store: GlassPadStore
    let showBanner: (String, Bool) -> Void

    @State private var section: SectionChoice = .hidden
    @State private var hiddenSearch = ""
    @State private var showSuggestionsSheet = false
    @State private var selectedSuggestions: Set<String> = []
    @State private var newCategoryName = ""
    @State private var newCategorySymbol = "tag"
    @State private var editingCategory: CustomCategory?

    var body: some View {
        VStack(spacing: 0) {
            Picker("Apps Section", selection: $section) {
                ForEach(SectionChoice.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Divider()

            Group {
                switch section {
                case .hidden:
                    hiddenAppsContent
                case .categories:
                    categoriesContent
                case .folders:
                    scanFoldersContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(isPresented: $showSuggestionsSheet) {
            clutterSuggestionsSheet
        }
        .sheet(item: $editingCategory) { category in
            CustomCategoryEditorSheet(categoryID: category.id, store: store) {
                editingCategory = nil
            }
        }
    }

    private var hiddenAppsContent: some View {
        let hiddenApps = store.hiddenAppsList().filter {
            hiddenSearch.isEmpty || store.displayName(for: $0).localizedCaseInsensitiveContains(hiddenSearch)
        }

        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                TextField("Filter hidden apps…", text: $hiddenSearch)
                    .textFieldStyle(.roundedBorder)

                Button {
                    let suggestions = store.suggestedClutterApps()
                    selectedSuggestions = Set(suggestions.map(\.id))
                    showSuggestionsSheet = true
                } label: {
                    Label("Find Helpers…", systemImage: "line.3.horizontal.decrease.circle")
                }

                Button("Restore All") {
                    store.unhideAll()
                    showBanner("Restored all hidden applications.", false)
                }
                .disabled(store.hiddenAppIDs.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)

            if hiddenApps.isEmpty {
                ContentUnavailableView(
                    "No Hidden Apps",
                    systemImage: "eye",
                    description: Text("Right-click any app and choose Hide App, or use Find Helpers above.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(hiddenApps) { app in
                    HStack(spacing: 12) {
                        AsyncAppIconView(app: app, store: store, size: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.displayName(for: app))
                                .font(.body.weight(.medium))
                            Text(app.bundleIdentifier)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Restore") {
                            store.unhide(appID: app.id)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var categoriesContent: some View {
        Form {
            Section("New Custom Category") {
                HStack(spacing: 10) {
                    Picker("Icon", selection: $newCategorySymbol) {
                        ForEach(["tag", "briefcase", "terminal", "paintbrush", "gamecontroller", "music.note", "star", "bolt", "globe"], id: \.self) { sym in
                            Image(systemName: sym).tag(sym)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 66)

                    TextField("", text: $newCategoryName, prompt: Text("Category name…"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)

                    Button("Add") {
                        if let created = store.createCustomCategory(name: newCategoryName, symbolName: newCategorySymbol) {
                            newCategoryName = ""
                            showBanner("Added category \"\(created.name)\".", false)
                        }
                    }
                    .disabled(newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            Section("Custom Categories (\(store.customCategories.count))") {
                if store.customCategories.isEmpty {
                    Text("Right-click any app in GlassPad to assign it to a category, or create one above.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.customCategories) { category in
                        HStack {
                            Label(category.name, systemImage: category.symbolName)
                            Spacer()
                            Text("\(category.appIDs.count) apps")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Assign Apps…") {
                                editingCategory = category
                            }
                            .font(.caption)

                            Button(role: .destructive) {
                                store.deleteCustomCategory(id: category.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var scanFoldersContent: some View {
        Form {
            Section("Scanned Application Folders") {
                Text("Standard locations (/Applications, ~/Applications, /System/Applications, Utilities, and Safari Cryptex) are always included.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(store.preferences.customScanDirectories, id: \.self) { dir in
                    HStack {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                        Text(dir)
                            .font(.callout.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button(role: .destructive) {
                            store.removeCustomScanDirectory(dir)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }

                HStack {
                    Button {
                        chooseCustomDirectory()
                    } label: {
                        Label("Add Folder…", systemImage: "folder.badge.plus")
                    }

                    Spacer()

                    Button {
                        Task {
                            await store.refreshApps()
                            showBanner("Indexed \(store.allApps.count) apps.", false)
                        }
                    } label: {
                        Label("Rescan Now", systemImage: "arrow.clockwise")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func chooseCustomDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Add Folder"

        if panel.runModal() == .OK, let url = panel.url {
            do {
                try store.addCustomScanDirectory(url.path)
                showBanner("Added scan directory: \(url.path)", false)
            } catch {
                showBanner(error.localizedDescription, true)
            }
        }
    }

    private var clutterSuggestionsSheet: some View {
        let suggestions = store.suggestedClutterApps()
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Helper & Uninstaller Apps")
                    .font(.headline)
                Text("Select background helpers or uninstallers to hide from the main grid.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if suggestions.isEmpty {
                ContentUnavailableView(
                    "No Helpers Found",
                    systemImage: "checkmark.circle",
                    description: Text("No obvious uninstaller or helper app clutter was detected.")
                )
                .frame(height: 220)
            } else {
                List(suggestions) { app in
                    Toggle(
                        isOn: Binding(
                            get: { selectedSuggestions.contains(app.id) },
                            set: { on in
                                if on { selectedSuggestions.insert(app.id) }
                                else { selectedSuggestions.remove(app.id) }
                            }
                        )
                    ) {
                        HStack(spacing: 10) {
                            AsyncAppIconView(app: app, store: store, size: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(store.displayName(for: app))
                                    .font(.body.weight(.medium))
                                Text(app.bundleURL.path)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }
                .frame(height: 300)
            }

            HStack {
                Spacer()
                Button("Cancel") { showSuggestionsSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button("Hide Selected (\(selectedSuggestions.count))") {
                    let count = selectedSuggestions.count
                    store.hideApps(Array(selectedSuggestions))
                    showSuggestionsSheet = false
                    showBanner("Hid \(count) helper app(s).", false)
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedSuggestions.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 500)
    }
}

private struct CustomCategoryEditorSheet: View {
    let categoryID: UUID
    @Bindable var store: GlassPadStore
    let onDismiss: () -> Void

    @State private var search = ""

    private var category: CustomCategory? {
        store.customCategories.first { $0.id == categoryID }
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Assign Apps to \(category?.name ?? "Category")")
                    .font(.headline)
                Spacer()
                Button("Done", action: onDismiss)
                    .buttonStyle(.borderedProminent)
            }

            TextField("Filter apps…", text: $search)
                .textFieldStyle(.roundedBorder)

            List(store.allApps.filter {
                search.isEmpty || store.displayName(for: $0).localizedCaseInsensitiveContains(search)
            }) { app in
                Toggle(
                    isOn: Binding(
                        get: { store.app(app.id, isInCustomCategory: categoryID) },
                        set: { _ in store.toggleApp(app.id, inCustomCategory: categoryID) }
                    )
                ) {
                    HStack(spacing: 10) {
                        AsyncAppIconView(app: app, store: store, size: 24)
                        Text(store.displayName(for: app))
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 440, height: 480)
    }
}
