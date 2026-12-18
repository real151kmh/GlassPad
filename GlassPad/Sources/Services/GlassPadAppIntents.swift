import AppIntents
import Foundation

/// MainActor bridge connecting Apple `AppIntents` to GlassPad's live runtime controllers.
@MainActor
final class AppIntentBridge {
    static let shared = AppIntentBridge()

    var onToggle: (@MainActor () -> Void)?
    var onOpenTarget: (@MainActor (_ space: String?, _ category: String?, _ folder: String?) -> Void)?
    var onSwitchEra: (@MainActor (GlassEra) -> Void)?
    var onSetPresentationMode: (@MainActor (PresentationMode?) -> Void)?

    private init() {}

    func waitForReady(timeoutMs: Int = 1500) async {
        let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
        while onToggle == nil && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
    }
}

enum IntentPresentationOption: String, AppEnum {
    case toggle
    case floating
    case fullscreen

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Window Mode")
    static let caseDisplayRepresentations: [IntentPresentationOption: DisplayRepresentation] = [
        .toggle: "Toggle Mode",
        .floating: "Floating Window",
        .fullscreen: "Fullscreen Overlay",
    ]
}

enum IntentGlassEraOption: String, AppEnum {
    case tahoe26
    case refined27
    case classicFrosted

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Liquid Glass Era")
    static let caseDisplayRepresentations: [IntentGlassEraOption: DisplayRepresentation] = [
        .tahoe26: "macOS 26 (Tahoe Liquid Glass)",
        .refined27: "macOS 27 (Refined Liquid Glass)",
        .classicFrosted: "Classic Frosted",
    ]

    var modelEra: GlassEra {
        switch self {
        case .tahoe26: return .tahoe26
        case .refined27: return .refined27
        case .classicFrosted: return .classicFrosted
        }
    }
}

struct ToggleGlassPadIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle GlassPad"
    static let description = IntentDescription("Opens or closes the GlassPad application launcher.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        await AppIntentBridge.shared.waitForReady()
        AppIntentBridge.shared.onToggle?()
        return .result()
    }
}

struct OpenGlassPadSpaceIntent: AppIntent {
    static let title: LocalizedStringResource = "Open GlassPad to Space"
    static let description = IntentDescription("Opens GlassPad and switches directly to a named Workspace.")
    static let openAppWhenRun = true

    @Parameter(title: "Space Name")
    var spaceName: String

    @MainActor
    func perform() async throws -> some IntentResult {
        await AppIntentBridge.shared.waitForReady()
        AppIntentBridge.shared.onOpenTarget?(spaceName, nil, nil)
        return .result()
    }
}

struct OpenGlassPadCategoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Open GlassPad Category or Folder"
    static let description = IntentDescription("Opens GlassPad filtered to a specific category or folder.")
    static let openAppWhenRun = true

    @Parameter(title: "Category Name")
    var categoryName: String?

    @Parameter(title: "Folder Name")
    var folderName: String?

    @MainActor
    func perform() async throws -> some IntentResult {
        await AppIntentBridge.shared.waitForReady()
        AppIntentBridge.shared.onOpenTarget?(nil, categoryName, folderName)
        return .result()
    }
}

struct SwitchGlassEraIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch Liquid Glass Era"
    static let description = IntentDescription("Changes GlassPad's active Liquid Glass preset.")
    static let openAppWhenRun = true

    @Parameter(title: "Glass Era")
    var era: IntentGlassEraOption

    @MainActor
    func perform() async throws -> some IntentResult {
        await AppIntentBridge.shared.waitForReady()
        AppIntentBridge.shared.onSwitchEra?(era.modelEra)
        return .result()
    }
}

struct TogglePresentationModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch GlassPad Window Mode"
    static let description = IntentDescription("Switches GlassPad between Floating Window and Fullscreen Overlay.")
    static let openAppWhenRun = true

    @Parameter(title: "Mode", default: .toggle)
    var mode: IntentPresentationOption

    @MainActor
    func perform() async throws -> some IntentResult {
        await AppIntentBridge.shared.waitForReady()
        let mapped: PresentationMode? = {
            switch mode {
            case .toggle: return nil
            case .floating: return .floating
            case .fullscreen: return .fullscreen
            }
        }()
        AppIntentBridge.shared.onSetPresentationMode?(mapped)
        return .result()
    }
}

struct GlassPadShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToggleGlassPadIntent(),
            phrases: [
                "Toggle \(.applicationName)",
                "Open \(.applicationName)",
            ],
            shortTitle: "Toggle GlassPad",
            systemImageName: "square.grid.3x3"
        )
        AppShortcut(
            intent: TogglePresentationModeIntent(),
            phrases: [
                "Switch \(.applicationName) window mode",
            ],
            shortTitle: "Switch Window Mode",
            systemImageName: "rectangle.expand.vertical"
        )
    }
}
