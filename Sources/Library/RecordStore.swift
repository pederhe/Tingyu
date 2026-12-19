import Foundation

// The queue checkpoint is small and frequent. The identity/analysis snapshot
// changes only on scan, migration or analysis. Install a new immutable file
// before publishing its key; delete the previous file only after both writes.
final class RecordStore {
    private struct Registry: Codable {
        var known: [String: Anchor]
        var measurements: [String: Measurement]
    }
    private var installed: UUID?
    private var installedReceipt: UUID?
    private(set) var unavailable = false
    private var generation: UInt64?
    private let settings: URL
    private let directory: URL
    init(_ settings: URL) {
        self.settings = settings
        directory = settings.deletingLastPathComponent().appendingPathComponent("Records", isDirectory: true)
    }
    private func file(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".json") }

    // Called once at launch, then access is serialized on Player.writer.
    func read() throws -> Settings {
        var state = try JSONDecoder().decode(Settings.self, from: Data(contentsOf: settings))
        installedReceipt = state.curationReceipt
        if let id = state.registryFile {
            guard let data = try? Data(contentsOf: file(id)),
                  let registry = try? JSONDecoder().decode(Registry.self, from: data) else {
                // Preserve the independent preferences and all user edits.
                // Keep the bad file for recovery and rebuild identities on scan.
                unavailable = true
                state.registryFile = nil
                return state
            }
            state.shelf.known = registry.known
            state.shelf.measurements = registry.measurements
            installed = id
            generation = 0
            state.registryFile = nil
        }
        return state
    }
    func write(_ state: Settings, revision: UInt64) throws {
        var lightweight = state
        let previous = installed
        let empty = state.shelf.known.isEmpty && state.shelf.measurements.isEmpty
        var id = empty ? nil : installed
        if !empty && (generation != revision || id == nil) {
            let fresh = UUID()
            let registry = Registry(known: state.shelf.known, measurements: state.shelf.measurements)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(registry).write(to: file(fresh), options: .atomic)
            id = fresh
        }
        lightweight.registryFile = id
        lightweight.collection?.known = [:]
        lightweight.collection?.measurements = [:]
        do {
            try JSONEncoder().encode(lightweight).write(to: settings, options: .atomic)
        } catch {
            if let id, id != previous { try? FileManager.default.removeItem(at: file(id)) }
            throw error
        }
        installed = id
        generation = revision
        if let old = installedReceipt, old != state.curationReceipt {
            try? FileManager.default.removeItem(at: CurationReceipt.url(old))
        }
        installedReceipt = state.curationReceipt
        if let previous, previous != installed { try? FileManager.default.removeItem(at: file(previous)) }
    }
}
