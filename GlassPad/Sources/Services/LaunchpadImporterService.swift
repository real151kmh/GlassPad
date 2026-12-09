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
}
