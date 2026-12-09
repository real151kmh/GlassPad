import SQLite3
import XCTest
@testable import GlassPad

final class LaunchpadImporterTests: XCTestCase {
    private func makeInstalledApps() -> [String: AppItem] {
        let items = [
            ("com.apple.Safari", "Safari"),
            ("com.apple.Terminal", "Terminal"),
            ("com.apple.Notes", "Notes"),
        ].map { id, name in
            AppItem(
                id: id,
                bundleIdentifier: id,
                name: name,
                localizedName: name,
                bundleURL: URL(fileURLWithPath: "/Applications/\(name).app"),
                category: .utilities,
                addedDate: Date(),
                version: "1.0",
                isSystemApp: false,
                lastModified: Date()
            )
        }
        return Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
    }

    func testReadsSyntheticLaunchpadSQLiteReadOnlyAndRejectsCorruptDB() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlassPadLaunchpadTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("launchpad.db")

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        let sql = """
        CREATE TABLE items (rowid INTEGER PRIMARY KEY, uuid TEXT, flags INTEGER, type INTEGER, parent_id INTEGER, ordering INTEGER);
        CREATE TABLE groups (item_id INTEGER PRIMARY KEY, category_id INTEGER, title TEXT);
        CREATE TABLE apps (item_id INTEGER PRIMARY KEY, title TEXT, bundleid TEXT);

        INSERT INTO items VALUES (1, 'root', 0, 1, 0, 0);
        INSERT INTO items VALUES (2, 'page1', 0, 3, 1, 0);
        INSERT INTO items VALUES (3, 'safari', 0, 4, 2, 0);
        INSERT INTO items VALUES (4, 'folder1', 0, 2, 2, 1);
        INSERT INTO items VALUES (5, 'folderpage', 0, 3, 4, 0);
        INSERT INTO items VALUES (6, 'terminal', 0, 4, 5, 0);
        INSERT INTO items VALUES (7, 'notes', 0, 4, 5, 1);
        INSERT INTO items VALUES (8, 'missing', 0, 4, 2, 2);

        INSERT INTO groups VALUES (4, 0, 'System Tools');
        INSERT INTO apps VALUES (3, 'Safari', 'com.apple.Safari');
        INSERT INTO apps VALUES (6, 'Terminal', 'com.apple.Terminal');
        INSERT INTO apps VALUES (7, 'Notes', 'com.apple.Notes');
        INSERT INTO apps VALUES (8, 'Ghost App', 'com.nonexistent.Ghost');
        """
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if let errMsg { sqlite3_free(errMsg) }
        sqlite3_close(db)
        XCTAssertEqual(rc, SQLITE_OK)

        let beforeModDate = try FileManager.default.attributesOfItem(atPath: dbURL.path)[.modificationDate] as? Date

        let preview = try LaunchpadImporterService.previewImport(from: dbURL, installedAppsByID: makeInstalledApps())
        XCTAssertEqual(preview.rootAppIDs, ["com.apple.Safari"])
        XCTAssertEqual(preview.folders.count, 1)
        XCTAssertEqual(preview.folders.first?.name, "System Tools")
        XCTAssertEqual(preview.folders.first?.appIDs, ["com.apple.Terminal", "com.apple.Notes"])
        XCTAssertEqual(preview.unmatchedCount, 1)

        let afterModDate = try FileManager.default.attributesOfItem(atPath: dbURL.path)[.modificationDate] as? Date
        XCTAssertEqual(beforeModDate, afterModDate)

        // Corrupt non-SQLite file must throw cleanly
        let corruptURL = dir.appendingPathComponent("corrupt.db")
        try Data("NOT A SQLITE FILE".utf8).write(to: corruptURL)
        XCTAssertThrowsError(
            try LaunchpadImporterService.previewImport(from: corruptURL, installedAppsByID: makeInstalledApps())
        )
    }
}
