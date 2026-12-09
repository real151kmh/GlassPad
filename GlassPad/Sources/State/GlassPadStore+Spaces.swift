import AppKit
import Foundation

extension GlassPadStore {
    var activeSpace: LauncherSpace {
        spaces.first(where: { $0.id == activeSpaceID })
            ?? spaces.first
            ?? LauncherSpace(id: LauncherSpace.defaultPersonalID, name: "Personal")
    }

    func syncActiveSpaceBack() {
        guard let idx = spaces.firstIndex(where: { $0.id == activeSpaceID }) else { return }
        spaces[idx].entries = entries
        spaces[idx].favoriteAppIDs = favoriteAppIDs
        spaces[idx].hiddenAppIDs = hiddenAppIDs
    }

    func loadActiveSpaceIntoRoot() {
        if let space = spaces.first(where: { $0.id == activeSpaceID }) {
            entries = space.entries
            favoriteAppIDs = space.favoriteAppIDs
            hiddenAppIDs = space.hiddenAppIDs
        } else if let first = spaces.first {
            activeSpaceID = first.id
            entries = first.entries
            favoriteAppIDs = first.favoriteAppIDs
            hiddenAppIDs = first.hiddenAppIDs
        }
    }

    @discardableResult
    func createSpace(name: String, symbolName: String = "square.grid.3x3", copyCurrentLayout: Bool = false) -> LauncherSpace? {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
        guard !trimmed.isEmpty, spaces.count < StateValidator.maxSpaces else { return nil }
        syncActiveSpaceBack()

        let initialEntries: [LauncherEntry] = copyCurrentLayout
            ? entries
            : allApps
                .sorted { displayName(for: $0).localizedCaseInsensitiveCompare(displayName(for: $1)) == .orderedAscending }
                .map { .app($0.id) }

        let space = LauncherSpace(
            name: trimmed,
            symbolName: symbolName,
            entries: initialEntries,
            favoriteAppIDs: copyCurrentLayout ? favoriteAppIDs : [],
            hiddenAppIDs: copyCurrentLayout ? hiddenAppIDs : [],
            themeProfileID: nil,
            displayRule: .manual
        )
        spaces.append(space)
        switchToSpace(id: space.id)
        scheduleSave()
        return space
    }

    func switchToSpace(id: UUID) {
        guard id != activeSpaceID, let target = spaces.first(where: { $0.id == id }) else { return }
        syncActiveSpaceBack()
        activeSpaceID = target.id
        openFolderID = nil
        openSubfolderID = nil
        openSmartFolderID = nil
        currentPage = 0
        loadActiveSpaceIntoRoot()

        if let themeID = target.themeProfileID,
           let profile = allThemeProfiles.first(where: { $0.id == themeID }) {
            applyThemeProfile(profile)
        }
        onSpaceSwitched?(target)
        scheduleSave()
    }

    func switchToSpace(index: Int) {
        guard index >= 0, index < spaces.count else { return }
        switchToSpace(id: spaces[index].id)
    }

    func switchToSpace(named name: String) -> Bool {
        let target = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let space = spaces.first(where: { $0.name.caseInsensitiveCompare(target) == .orderedSame }) else {
            return false
        }
        switchToSpace(id: space.id)
        return true
    }

    func cycleSpace(delta: Int) {
        guard spaces.count > 1,
              let idx = spaces.firstIndex(where: { $0.id == activeSpaceID }) else { return }
        let next = (idx + delta + spaces.count) % spaces.count
        switchToSpace(id: spaces[next].id)
    }

    func renameSpace(id: UUID, to newName: String) {
        let trimmed = String(newName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
        guard !trimmed.isEmpty, let idx = spaces.firstIndex(where: { $0.id == id }) else { return }
        spaces[idx].name = trimmed
        scheduleSave()
    }

    func updateSpaceRule(id: UUID, rule: SpaceDisplayRule, themeProfileID: UUID? = nil) {
        guard let idx = spaces.firstIndex(where: { $0.id == id }) else { return }
        spaces[idx].displayRule = rule
        spaces[idx].themeProfileID = themeProfileID
        scheduleSave()
    }

    func deleteSpace(id: UUID) {
        guard spaces.count > 1 else { return }
        spaces.removeAll { $0.id == id }
        if activeSpaceID == id, let first = spaces.first {
            activeSpaceID = first.id
            loadActiveSpaceIntoRoot()
        }
        scheduleSave()
    }

    /// Evaluates optional display auto-switch rules against connected macOS displays.
    func evaluateAutoSwitchSpace(hasExternalDisplay: Bool, activeDisplayKey: String) {
        self.activeDisplayKey = activeDisplayKey

        if let exactMatch = spaces.first(where: {
            if case .specificDisplay(let key) = $0.displayRule { return key == activeDisplayKey }
            return false
        }) {
            switchToSpace(id: exactMatch.id)
            return
        }

        if hasExternalDisplay,
           let extSpace = spaces.first(where: { $0.displayRule == .externalMonitorConnected }) {
            switchToSpace(id: extSpace.id)
            return
        }

        if !hasExternalDisplay,
           let builtInSpace = spaces.first(where: { $0.displayRule == .builtInOnly }) {
            switchToSpace(id: builtInSpace.id)
        }
    }

    // MARK: - Per-Display Layout Profiles

    func effectiveColumns(forDisplayKey displayKey: String) -> Int {
        if let perDisplayCols = preferences.displayProfiles[displayKey]?.gridColumns {
            return perDisplayCols
        }
        return preferences.gridColumns
    }

    func setDisplayColumns(_ columns: Int, forDisplayKey displayKey: String) {
        updatePreferences { prefs in
            var profile = prefs.displayProfiles[displayKey] ?? DisplayLayoutProfile()
            profile.gridColumns = columns == 0 ? 0 : min(max(columns, 4), 10)
            prefs.displayProfiles[displayKey] = profile
            prefs.appearance.gridColumns = profile.gridColumns ?? prefs.appearance.gridColumns
        }
    }
}
