import AppIntents
import DuckyKit
import Foundation

// Scenes in the Shortcuts app and Spotlight, so a keyboard shortcut or an automation can use them.

struct SceneEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Scene"
    static let defaultQuery = SceneQuery()

    let id: UUID
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(_ scene: AudioScene) {
        id = scene.id
        name = scene.name
    }
}

struct SceneQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [SceneEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    @MainActor
    func suggestedEntities() async throws -> [SceneEntity] {
        (AppModel.shared?.scenes ?? []).map(SceneEntity.init)
    }
}

struct UseSceneIntent: AppIntent {
    static let title: LocalizedStringResource = "Use Scene"
    static let description = IntentDescription("Sets the output, volumes and Movie mode saved in a Ducky scene.")

    @Parameter(title: "Scene")
    var scene: SceneEntity

    static var parameterSummary: some ParameterSummary { Summary("Use the \(\.$scene) scene") }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let model = AppModel.shared, let saved = model.scenes.first(where: { $0.id == scene.id }) else {
            throw SceneError.deleted
        }
        model.applyScene(saved)
        return .result()
    }
}

enum SceneError: Error, CustomLocalizedStringResourceConvertible {
    case deleted

    var localizedStringResource: LocalizedStringResource { "That scene no longer exists in Ducky." }
}

struct DuckyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: UseSceneIntent(), phrases: ["Use \(\.$scene) in \(.applicationName)"], shortTitle: "Use Scene", systemImageName: "slider.horizontal.3")
    }
}
