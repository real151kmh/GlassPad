import Foundation
import SQLite3

/// Dry-run preview produced by reading the legacy macOS Launchpad SQLite database.
struct LaunchpadImportPreview: Equatable, Sendable {
    let sourcePath: String
    let folders: [AppFolder]
    let rootAppIDs: [String]
    let unmatchedCount: Int

    var totalMatchedApps: Int {
        rootAppIDs.count + folders.reduce(0) { $0 + $1.appIDs.count }
    }
}

enum LaunchpadImporterError: LocalizedError, Equatable, Sendable {
    case fileNotFound(String)
    case invalidSQLiteFile(String)
    case fileTooLarge
    case unreadableSchema(String)

    var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            return "Launchpad database not found at \(path)."
        case .invalidSQLiteFile(let detail):
            return "Selected file is not a valid SQLite Launchpad database (\(detail))."
        case .fileTooLarge:
            return "Database file exceeds the 50 MB safety limit."
        case .unreadableSchema(let detail):
            return "Could not read Launchpad tables: \(detail)"
        }
    }
}

/// Strictly read-only importer reconstructing folders and ordering from legacy macOS Launchpad SQLite DBs.
enum LaunchpadImporterService {
    private static let maxDBBytes = 50 * 1024 * 1024

    /// Resolves `$(getconf DARWIN_USER_DIR)/com.apple.dock.launchpad/db/db` if present on disk.
    static func defaultLaunchpadDBURL() -> URL? {
        let len = confstr(_CS_DARWIN_USER_DIR, nil, 0)
        guard len > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: len)
        guard confstr(_CS_DARWIN_USER_DIR, &buf, len) > 0 else { return nil }
        let bytes = buf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        let userDir = String(decoding: bytes, as: UTF8.self)
        let dbURL = URL(fileURLWithPath: userDir, isDirectory: true)
            .appendingPathComponent("com.apple.dock.launchpad/db/db", isDirectory: false)
        return FileManager.default.isReadableFile(atPath: dbURL.path) ? dbURL : nil
    }

    static func previewImport(
        from dbURL: URL,
        installedAppsByID: [String: AppItem]
    ) throws -> LaunchpadImportPreview {
        let canonical = dbURL.resolvingSymlinksInPath().standardizedFileURL
        let fm = FileManager.default
        guard canonical.isFileURL, fm.fileExists(atPath: canonical.path) else {
            throw LaunchpadImporterError.fileNotFound(canonical.path)
        }

        let attrs = try fm.attributesOfItem(atPath: canonical.path)
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        guard size <= maxDBBytes else {
            throw LaunchpadImporterError.fileTooLarge
        }
        guard size >= 100 else {
            throw LaunchpadImporterError.invalidSQLiteFile("File is empty or truncated")
        }

        // Verify SQLite magic header ("SQLite format 3\0")
        let handle = try FileHandle(forReadingFrom: canonical)
        defer { try? handle.close() }
        let headerData = try handle.read(upToCount: 16) ?? Data()
        guard headerData == Data("SQLite format 3\0".utf8) else {
            throw LaunchpadImporterError.invalidSQLiteFile("Invalid header signature")
        }

        var db: OpaquePointer?
        let openFlags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(canonical.path, &db, openFlags, nil) == SQLITE_OK, let db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed"
            if let db { sqlite3_close(db) }
            throw LaunchpadImporterError.invalidSQLiteFile(msg)
        }
        defer { sqlite3_close(db) }

        sqlite3_exec(db, "PRAGMA query_only = ON;", nil, nil, nil)

        struct RawItem {
            let rowid: Int64
            let type: Int
            let parentID: Int64
            let ordering: Int
        }

        let items = try queryItems(db: db)
        let groupTitles = try queryGroupTitles(db: db)
        let appBundleIDs = try queryAppBundleIDs(db: db)

        // Identify root / page containers (type 1 = root, type 2 = folder/group, type 3 = page, type 4 = app)
        // Standard Apple Launchpad hierarchy: root (parent_id 0, type 1) -> pages (type 3) -> apps (type 4) or folders (type 2 -> page type 3 -> apps type 4).
        let childrenByParent = Dictionary(grouping: items, by: \.parentID)
            .mapValues { $0.sorted { $0.ordering < $1.ordering } }

        var folders: [AppFolder] = []
        var rootAppIDs: [String] = []
        var seenApps: Set<String> = []
        var unmatchedCount = 0

        func resolveApp(_ itemID: Int64) {
            guard let bundleID = appBundleIDs[itemID], !bundleID.isEmpty else { return }
            if installedAppsByID[bundleID] != nil {
                if seenApps.insert(bundleID).inserted {
                    rootAppIDs.append(bundleID)
                }
            } else {
                unmatchedCount += 1
            }
        }

        func collectFolderApps(_ parentID: Int64, into list: inout [String]) {
            for child in childrenByParent[parentID] ?? [] {
                if child.type == 4, let bundleID = appBundleIDs[child.rowid] {
                    if installedAppsByID[bundleID] != nil {
                        if seenApps.insert(bundleID).inserted {
                            list.append(bundleID)
                        }
                    } else {
                        unmatchedCount += 1
                    }
                } else if child.type == 3 {
                    collectFolderApps(child.rowid, into: &list)
                }
            }
        }

        func walkRootContainer(_ containerID: Int64) {
            for child in childrenByParent[containerID] ?? [] {
                switch child.type {
                case 3:
                    // Page inside root
                    walkRootContainer(child.rowid)
                case 2:
                    // Launchpad Folder
                    let title = groupTitles[child.rowid]?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let resolvedName = (title?.isEmpty == false ? title : nil) ?? "Imported Folder"
                    var memberIDs: [String] = []
                    collectFolderApps(child.rowid, into: &memberIDs)
                    if !memberIDs.isEmpty {
                        folders.append(AppFolder(name: String(resolvedName.prefix(StateValidator.maxTitleLength)), appIDs: memberIDs))
                    }
                case 4:
                    resolveApp(child.rowid)
                default:
                    break
                }
            }
        }

        // Locate root container (rowid 1 or type == 1 with parent_id == 0)
        if let rootItem = items.first(where: { $0.type == 1 && $0.parentID == 0 }) ?? items.first(where: { $0.parentID == 0 }) {
            walkRootContainer(rootItem.rowid)
        } else {
            // Fallback for flattened synthetic schemas: read parent_id = 0 directly
            walkRootContainer(0)
        }

        return LaunchpadImportPreview(
            sourcePath: canonical.path,
            folders: folders,
            rootAppIDs: rootAppIDs,
            unmatchedCount: unmatchedCount
        )
    }

    private static func queryItems(db: OpaquePointer) throws -> [(rowid: Int64, type: Int, parentID: Int64, ordering: Int)] {
        let sql = "SELECT rowid, type, parent_id, ordering FROM items;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw LaunchpadImporterError.unreadableSchema(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        var rows: [(rowid: Int64, type: Int, parentID: Int64, ordering: Int)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let rowid = sqlite3_column_int64(stmt, 0)
            let type = Int(sqlite3_column_int(stmt, 1))
            let parentID = sqlite3_column_int64(stmt, 2)
            let ordering = Int(sqlite3_column_int(stmt, 3))
            rows.append((rowid, type, parentID, ordering))
        }
        return rows
    }

    private static func queryGroupTitles(db: OpaquePointer) throws -> [Int64: String] {
        let sql = "SELECT item_id, title FROM groups;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw LaunchpadImporterError.unreadableSchema(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        var result: [Int64: String] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let itemID = sqlite3_column_int64(stmt, 0)
            if let cStr = sqlite3_column_text(stmt, 1) {
                result[itemID] = String(cString: cStr)
            }
        }
        return result
    }

    private static func queryAppBundleIDs(db: OpaquePointer) throws -> [Int64: String] {
        let sql = "SELECT item_id, bundleid FROM apps;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw LaunchpadImporterError.unreadableSchema(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        var result: [Int64: String] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let itemID = sqlite3_column_int64(stmt, 0)
            if let cStr = sqlite3_column_text(stmt, 1) {
                result[itemID] = String(cString: cStr)
            }
        }
        return result
    }

    // MARK: - Third-Party Launcher JSON Import (Launchie, LaunchOS, LaunchNext)

    private static let maxJSONBytes = 10 * 1024 * 1024

    static func previewThirdPartyJSONImport(
        from jsonURL: URL,
        installedAppsByID: [String: AppItem]
    ) throws -> LaunchpadImportPreview {
        let canonical = jsonURL.resolvingSymlinksInPath().standardizedFileURL
        let fm = FileManager.default
        guard canonical.isFileURL, fm.fileExists(atPath: canonical.path) else {
            throw LaunchpadImporterError.fileNotFound(canonical.path)
        }

        let attrs = try fm.attributesOfItem(atPath: canonical.path)
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        guard size <= maxJSONBytes else {
            throw LaunchpadImporterError.unreadableSchema("JSON file exceeds 10 MB safety limit.")
        }
        guard size >= 2 else {
            throw LaunchpadImporterError.unreadableSchema("JSON file is empty.")
        }

        let data = try Data(contentsOf: canonical)
        let rootObject: Any
        do {
            rootObject = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw LaunchpadImporterError.unreadableSchema("Invalid JSON syntax: \(error.localizedDescription)")
        }

        var byLowerID: [String: String] = [:]
        var byPath: [String: String] = [:]
        var byLowerName: [String: String] = [:]
        for app in installedAppsByID.values {
            byLowerID[app.id.lowercased()] = app.id
            byLowerID[app.bundleIdentifier.lowercased()] = app.id
            byPath[app.bundleURL.standardizedFileURL.path.lowercased()] = app.id
            let n1 = app.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let n2 = app.localizedName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !n1.isEmpty { byLowerName[n1] = app.id }
            if !n2.isEmpty { byLowerName[n2] = app.id }
        }

        var folders: [AppFolder] = []
        var rootAppIDs: [String] = []
        var seenApps: Set<String> = []
        var unmatchedCount = 0

        func resolveAppID(from value: Any) -> String? {
            if let str = value as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                if let exact = installedAppsByID[trimmed]?.id { return exact }
                let lower = trimmed.lowercased()
                if let byID = byLowerID[lower] { return byID }
                let normalizedPath = URL(fileURLWithPath: trimmed).standardizedFileURL.path.lowercased()
                if let byP = byPath[normalizedPath] { return byP }
                if let byN = byLowerName[lower] { return byN }
                return nil
            }
            if let dict = value as? [String: Any] {
                for key in ["bundleIdentifier", "bundleId", "bundle_id", "appID", "appId", "identifier", "id"] {
                    if let s = dict[key] as? String {
                        let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if let matched = installedAppsByID[s]?.id ?? byLowerID[lower] {
                            return matched
                        }
                    }
                }
                for key in ["path", "bundlePath", "appPath", "url", "bundleURL"] {
                    if let p = dict[key] as? String {
                        let cleaned = p.replacingOccurrences(of: "file://", with: "")
                        let normalizedPath = URL(fileURLWithPath: cleaned).standardizedFileURL.path.lowercased()
                        if let matched = byPath[normalizedPath] {
                            return matched
                        }
                    }
                }
                for key in ["name", "title", "displayName", "appName"] {
                    if let n = dict[key] as? String {
                        let lower = n.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if let matched = byLowerName[lower] {
                            return matched
                        }
                    }
                }
            }
            return nil
        }

        func isFolderDictionary(_ dict: [String: Any]) -> (name: String, children: [Any])? {
            let childKeys = ["apps", "appIDs", "appIds", "items", "children"]
            guard let childrenKey = childKeys.first(where: { dict[$0] is [Any] }),
                  let children = dict[childrenKey] as? [Any] else {
                return nil
            }
            let typeString = (dict["type"] as? String ?? dict["kind"] as? String ?? "").lowercased()
            let hasTitle = (dict["name"] as? String)?.isEmpty == false || (dict["title"] as? String)?.isEmpty == false
            if typeString == "folder" || typeString == "group" || hasTitle {
                let rawTitle = (dict["name"] as? String)
                    ?? (dict["title"] as? String)
                    ?? "Imported Folder"
                let cleanTitle = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                return (cleanTitle.isEmpty ? "Imported Folder" : cleanTitle, children)
            }
            return nil
        }

        func looksLikeAppReference(_ dict: [String: Any]) -> Bool {
            let keys = ["bundleIdentifier", "bundleId", "bundle_id", "appID", "appId", "path", "bundlePath", "url", "name", "title"]
            return keys.contains { dict[$0] is String }
        }

        func collectFolderMembers(_ items: [Any], depth: Int) -> [String] {
            guard depth < 8 else { return [] }
            var memberIDs: [String] = []
            for item in items {
                if let str = item as? String {
                    if let resolved = resolveAppID(from: str) {
                        if seenApps.insert(resolved).inserted {
                            memberIDs.append(resolved)
                        }
                    } else if !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        unmatchedCount += 1
                    }
                } else if let dict = item as? [String: Any] {
                    if let nested = isFolderDictionary(dict) {
                        memberIDs.append(contentsOf: collectFolderMembers(nested.children, depth: depth + 1))
                    } else if let resolved = resolveAppID(from: dict) {
                        if seenApps.insert(resolved).inserted {
                            memberIDs.append(resolved)
                        }
                    } else if looksLikeAppReference(dict) {
                        unmatchedCount += 1
                    }
                }
            }
            return memberIDs
        }

        func walk(_ node: Any, depth: Int) {
            guard depth < 12 else { return }
            if let array = node as? [Any] {
                for element in array {
                    if let str = element as? String {
                        if let resolved = resolveAppID(from: str) {
                            if seenApps.insert(resolved).inserted {
                                rootAppIDs.append(resolved)
                            }
                        } else if !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            unmatchedCount += 1
                        }
                    } else {
                        walk(element, depth: depth + 1)
                    }
                }
                return
            }

            guard let dict = node as? [String: Any] else { return }

            // Unwrap wrapper objects that carry `folder` / `app` enum dictionaries
            if let wrappedFolder = dict["folder"] as? [String: Any] {
                walk(wrappedFolder, depth: depth + 1)
                return
            }

            if let folderSpec = isFolderDictionary(dict) {
                let members = collectFolderMembers(folderSpec.children, depth: depth + 1)
                if !members.isEmpty {
                    folders.append(
                        AppFolder(
                            name: String(folderSpec.name.prefix(StateValidator.maxTitleLength)),
                            appIDs: members
                        )
                    )
                }
                return
            }

            let containerKeys = ["entries", "items", "apps", "folders", "pages", "groups", "spaces", "layout", "dock", "grid"]
            var traversedContainer = false
            for key in containerKeys {
                if let child = dict[key] {
                    traversedContainer = true
                    walk(child, depth: depth + 1)
                }
            }

            if !traversedContainer && looksLikeAppReference(dict) {
                if let resolved = resolveAppID(from: dict) {
                    if seenApps.insert(resolved).inserted {
                        rootAppIDs.append(resolved)
                    }
                } else {
                    unmatchedCount += 1
                }
            }
        }

        walk(rootObject, depth: 0)

        guard !folders.isEmpty || !rootAppIDs.isEmpty || unmatchedCount > 0 else {
            throw LaunchpadImporterError.unreadableSchema("No launcher entries or folders found in JSON file.")
        }

        return LaunchpadImportPreview(
            sourcePath: canonical.path,
            folders: folders,
            rootAppIDs: rootAppIDs,
            unmatchedCount: unmatchedCount
        )
    }
}
