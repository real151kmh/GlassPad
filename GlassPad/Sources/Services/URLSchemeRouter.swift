import Foundation

/// Validated commands parsed from the `glasspad://` URL scheme.
enum GlassPadURLCommand: Equatable, Sendable {
    case toggle
    case open(space: String?, category: String?, folder: String?)
    case openSettings
    case search(query: String)
    case setMode(PresentationMode)
    case setEra(GlassEra)
}

enum URLSchemeValidationError: LocalizedError, Equatable, Sendable {
    case invalidScheme
    case unsupportedAction(String)
    case unsafeInput

    var errorDescription: String? {
        switch self {
        case .invalidScheme: return "URL scheme must be glasspad://."
        case .unsupportedAction(let action): return "Unsupported GlassPad URL action: \(action)"
        case .unsafeInput: return "URL contains invalid, control, or oversized parameters."
        }
    }
}

/// Strictly validates and parses incoming `glasspad://` deep links without executing arbitrary commands.
enum URLSchemeRouter {
    static let maxParamLength = 120

    static func parse(_ url: URL) throws -> GlassPadURLCommand {
        guard url.scheme?.lowercased() == "glasspad",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw URLSchemeValidationError.invalidScheme
        }

        let hostAction = (components.host ?? "").lowercased()
        let queryItems = Dictionary(
            (components.queryItems ?? []).compactMap { item -> (String, String)? in
                guard let val = item.value else { return nil }
                return (item.name.lowercased(), val)
            },
            uniquingKeysWith: { _, latest in latest }
        )

        func sanitize(_ raw: String?) throws -> String? {
            guard let raw else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  trimmed.count <= maxParamLength,
                  !trimmed.contains(".."),
                  !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                throw URLSchemeValidationError.unsafeInput
            }
            return trimmed
        }

        switch hostAction {
        case "toggle", "":
            return .toggle
        case "settings":
            return .openSettings
        case "open":
            let space = try sanitize(queryItems["space"])
            let category = try sanitize(queryItems["category"])
            let folder = try sanitize(queryItems["folder"])
            return .open(space: space, category: category, folder: folder)
        case "search":
            guard let q = try sanitize(queryItems["q"]) else {
                throw URLSchemeValidationError.unsafeInput
            }
            return .search(query: q)
        case "mode":
            let modeStr = (try sanitize(queryItems["value"]))?.lowercased() ?? ""
            switch modeStr {
            case "floating": return .setMode(.floating)
            case "fullscreen", "maximized": return .setMode(.fullscreen)
            default: throw URLSchemeValidationError.unsupportedAction("mode=\(modeStr)")
            }
        case "era":
            let eraStr = (try sanitize(queryItems["value"]))?.lowercased() ?? ""
            switch eraStr {
            case "tahoe", "tahoe26", "26": return .setEra(.tahoe26)
            case "refined", "refined27", "27": return .setEra(.refined27)
            case "classic", "classicfrosted", "frosted": return .setEra(.classicFrosted)
            default: throw URLSchemeValidationError.unsupportedAction("era=\(eraStr)")
            }
        default:
            throw URLSchemeValidationError.unsupportedAction(hostAction)
        }
    }
}
