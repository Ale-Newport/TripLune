import Foundation
import SwiftData

enum Store {
    static let appGroup = "group.com.alejandronewport.triplune"
    private static var shared: ModelContainer?

    /// The single container used by the app UI, App Intents and background work in this process.
    static func sharedContainer(inMemory: Bool = false) -> ModelContainer {
        if let shared { return shared }
        let container = makeContainer(inMemory: inMemory)
        shared = container
        return container
    }

    /// The on-disk store lives in the App Group container (so widgets can read a snapshot) with complete-until-first-
    /// unlock file protection. Falls back to the app's own container when the group isn't available.
    static func makeContainer(inMemory: Bool = false) -> ModelContainer {
        let schema = Schema(AppSchema.models)
        let config: ModelConfiguration
        if inMemory {
            config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        } else if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
            let dir = groupURL.appendingPathComponent("Library/Application Support", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                     attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            config = ModelConfiguration(schema: schema, url: dir.appendingPathComponent("TripLune.store"))
        } else {
            config = ModelConfiguration(schema: schema)
        }
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            // A corrupt or incompatible store must not brick the app: move it aside and start fresh.
            if let url = config.url as URL?, FileManager.default.fileExists(atPath: url.path) {
                let backup = url.deletingLastPathComponent().appendingPathComponent("TripLune-\(Int(Date().timeIntervalSince1970)).store.bak")
                try? FileManager.default.moveItem(at: url, to: backup)
            }
            return try! ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)])
        }
    }

    static func profile(in context: ModelContext) -> TravelerProfile {
        if let existing = try? context.fetch(FetchDescriptor<TravelerProfile>()).first { return existing }
        let profile = TravelerProfile()
        context.insert(profile)
        return profile
    }
}

extension ModelContext {
    func saveQuietly() {
        do { try save() } catch { print("SwiftData save failed: \(error)") }
    }
}
