import Foundation

/// Atomic JSON persistence, crash-safe synchronous quit flush, and rolling auto-backups.
actor PersistenceService {
    nonisolated let stateFileURL: URL
    private let backupsDirectoryURL: URL
    private let fileManager = FileManager.default
    private let maxAutoBackups = 10

    init(stateFileURL: URL? = nil) {
        let fm = FileManager.default
        if let stateFileURL {
            self.stateFileURL = stateFileURL
            self.backupsDirectoryURL = stateFileURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
        } else {
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            let appDir = appSupport.appendingPathComponent("com.151kmh.GlassPad", isDirectory: true)
            self.stateFileURL = appDir.appendingPathComponent("state.json", isDirectory: false)
            self.backupsDirectoryURL = appDir.appendingPathComponent("Backups", isDirectory: true)
        }
    }

    func loadState() -> GlassPadState {
        guard fileManager.fileExists(atPath: stateFileURL.path),
              let data = try? Data(contentsOf: stateFileURL, options: [.mappedIfSafe]),
              let decoded = try? decodeValidated(from: data) else {
            return GlassPadState()
        }
        return decoded
    }

    func saveState(_ state: GlassPadState) throws {
        try Self.saveStateSync(state, to: stateFileURL)
    }

    /// Synchronous atomic write used safely on `applicationWillTerminate` without deadlocking `@MainActor`.
    nonisolated static func saveStateSync(_ state: GlassPadState, to fileURL: URL) throws {
        let fm = FileManager.default
        let dirURL = fileURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: dirURL.path) {
            try fm.createDirectory(
                at: dirURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        let data = try encodeValidatedSync(state)
        try data.write(to: fileURL, options: [.atomic])
    }

    /// Creates a timestamped auto-backup snapshot prior to destructive actions (Launchpad import, restore, reset).
    func createAutoBackupSnapshot(_ state: GlassPadState, reason: String) -> URL? {
        do {
            if !fileManager.fileExists(atPath: backupsDirectoryURL.path) {
                try fileManager.createDirectory(
                    at: backupsDirectoryURL,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
            }
            let stamp = Int64(Date().timeIntervalSince1970)
            let cleanReason = reason.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "-", options: .regularExpression)
            let fileURL = backupsDirectoryURL.appendingPathComponent("auto-\(cleanReason)-\(stamp).json", isDirectory: false)
            let data = try Self.encodeValidatedSync(state)
            try data.write(to: fileURL, options: [.atomic])
            pruneOldAutoBackups()
            return fileURL
        } catch {
            return nil
        }
    }

    func encodeValidated(_ state: GlassPadState) throws -> Data {
        try Self.encodeValidatedSync(state)
    }

    nonisolated static func encodeValidatedSync(_ state: GlassPadState) throws -> Data {
        let sanitized = try StateValidator.validateAndSanitize(state)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(sanitized)
    }

    func decodeValidated(from data: Data) throws -> GlassPadState {
        guard data.count <= StateValidator.maxPayloadBytes else {
            throw BackupValidationError.payloadTooLarge(maxBytes: StateValidator.maxPayloadBytes)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded: GlassPadState
        do {
            decoded = try decoder.decode(GlassPadState.self, from: data)
        } catch {
            throw BackupValidationError.malformedJSON(error.localizedDescription)
        }

        return try StateValidator.validateAndSanitize(decoded)
    }

    private func pruneOldAutoBackups() {
        guard let files = try? fileManager.contentsOfDirectory(
            at: backupsDirectoryURL,
            includingPropertiesForKeys: [.creationDateKey]
        ) else {
            return
        }
        let sorted = files.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return lDate > rDate
        }
        if sorted.count > maxAutoBackups {
            for old in sorted.dropFirst(maxAutoBackups) {
                try? fileManager.removeItem(at: old)
            }
        }
    }
}
