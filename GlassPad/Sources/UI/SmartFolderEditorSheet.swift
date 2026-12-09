import SwiftUI

/// Create or edit a dynamic Smart Folder rule with tint selection.
struct SmartFolderEditorSheet: View {
    let existingFolder: SmartFolder?
    let store: GlassPadStore
    let onDismiss: () -> Void

    private enum RuleKind: String, CaseIterable, Identifiable {
        case currentlyRunning = "Currently Running Apps"
        case mostUsedTop = "Most Used Apps"
        case installedWithinDays = "Recently Installed Apps"
        case category = "App Category"
        case architecture = "CPU Architecture"
        case webApps = "Web & PWA Apps"
        case nameOrBundleContains = "Name or Bundle ID Contains"

        var id: String { rawValue }
    }

    @State private var name: String = ""
    @State private var ruleKind: RuleKind = .currentlyRunning
    @State private var selectedCategory: BuiltInCategory = .developerTools
    @State private var selectedArchitecture: AppArchitecture = .appleSilicon
    @State private var dayWindow: Int = 14
    @State private var topCount: Int = 12
    @State private var patternText: String = ""
    @State private var selectedColor: CodableColor = .auroraMint

    init(existingFolder: SmartFolder? = nil, store: GlassPadStore, onDismiss: @escaping () -> Void) {
        self.existingFolder = existingFolder
        self.store = store
        self.onDismiss = onDismiss
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "folder.badge.gearshape")
                    .font(.title2)
                    .foregroundStyle(selectedColor.swiftUIColor)
                Text(existingFolder == nil ? "New Smart Folder" : "Edit Smart Folder")
                    .font(.title3.weight(.semibold))
                Spacer()
            }

            Form {
                TextField("Folder Name", text: $name)
                    .textFieldStyle(.roundedBorder)

                Picker("Rule Type", selection: $ruleKind) {
                    ForEach(RuleKind.allCases) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }

                switch ruleKind {
                case .currentlyRunning, .webApps:
                    EmptyView()
                case .mostUsedTop:
                    Stepper("Top \(topCount) Apps", value: $topCount, in: 3...36, step: 3)
                case .installedWithinDays:
                    Stepper("Within Last \(dayWindow) Days", value: $dayWindow, in: 1...90, step: 7)
                case .category:
                    Picker("Category", selection: $selectedCategory) {
                        ForEach(BuiltInCategory.allCases) { cat in
                            Text(cat.displayName).tag(cat)
                        }
                    }
                case .architecture:
                    Picker("Architecture", selection: $selectedArchitecture) {
                        Text("Apple Silicon").tag(AppArchitecture.appleSilicon)
                        Text("Universal").tag(AppArchitecture.universal)
                        Text("Intel / Rosetta").tag(AppArchitecture.intel)
                    }
                case .nameOrBundleContains:
                    TextField("Keyword (e.g. Adobe, Xcode, com.apple)", text: $patternText)
                        .textFieldStyle(.roundedBorder)
                }

                HStack(spacing: 10) {
                    Text("Tint")
                    Spacer()
                    ForEach(CodableColor.curatedSwatches, id: \.name) { swatch in
                        Circle()
                            .fill(swatch.color.swiftUIColor)
                            .frame(width: 20, height: 20)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.primary, lineWidth: selectedColor == swatch.color ? 2.2 : 0)
                            )
                            .onTapGesture {
                                selectedColor = swatch.color
                            }
                            .accessibilityLabel(swatch.name)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                if let existingFolder {
                    Button("Delete", role: .destructive) {
                        store.deleteSmartFolder(id: existingFolder.id)
                        onDismiss()
                    }
                }
                Spacer()
                Button("Cancel") {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(existingFolder == nil ? "Create Smart Folder" : "Save") {
                    commit()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(ruleKind == .nameOrBundleContains && patternText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            loadExisting()
        }
    }

    private func loadExisting() {
        guard let existingFolder else {
            if name.isEmpty {
                name = "Running Now"
            }
            return
        }
        name = existingFolder.name
        selectedColor = existingFolder.tintColor ?? .auroraMint
        switch existingFolder.rule {
        case .currentlyRunning:
            ruleKind = .currentlyRunning
        case .installedWithinDays(let d):
            ruleKind = .installedWithinDays
            dayWindow = d
        case .architecture(let arch):
            ruleKind = .architecture
            selectedArchitecture = arch
        case .category(let cat):
            ruleKind = .category
            selectedCategory = cat
        case .nameOrBundleContains(let p):
            ruleKind = .nameOrBundleContains
            patternText = p
        case .mostUsedTop(let count):
            ruleKind = .mostUsedTop
            topCount = count
        case .webApps:
            ruleKind = .webApps
        }
    }

    private func buildRule() -> SmartFolderRule {
        switch ruleKind {
        case .currentlyRunning: return .currentlyRunning
        case .mostUsedTop: return .mostUsedTop(topCount)
        case .installedWithinDays: return .installedWithinDays(dayWindow)
        case .category: return .category(selectedCategory)
        case .architecture: return .architecture(selectedArchitecture)
        case .webApps: return .webApps
        case .nameOrBundleContains: return .nameOrBundleContains(patternText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func commit() {
        let rule = buildRule()
        let resolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? rule.displaySummary : name

        if var existing = existingFolder {
            existing.name = String(resolvedName.prefix(StateValidator.maxTitleLength))
            existing.rule = rule
            existing.tintColor = selectedColor
            existing.symbolName = rule.defaultSymbolName
            store.updateSmartFolder(existing)
        } else {
            _ = store.addSmartFolder(name: resolvedName, rule: rule, tintColor: selectedColor)
        }
        onDismiss()
    }
}
