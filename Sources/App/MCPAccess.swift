import Foundation

// Local permissions belong to this macOS account. They never enter portable
// library backups, recommendations or the client's launch configuration.
final class MCPAccess {
    struct Selection: Codable, Equatable {
        var enabled = false
        var permissions = MCPPermissions()
        var active: Bool { enabled && permissions != MCPPermissions() }
    }

    private struct Record: Codable {
        let selection: Selection
    }

    private let file: URL
    private(set) var selection = Selection()
    private(set) var unavailable = false
    private(set) var revision = UUID()

    init(directory: URL) {
        file = directory.appendingPathComponent("MCPSharing.json")
    }

    func load() {
        revision = UUID()
        selection = Selection()
        unavailable = false
        do {
            let data = try Data(contentsOf: file)
            selection = try JSONDecoder().decode(Record.self, from: data).selection
        } catch CocoaError.fileReadNoSuchFile {
            return
        } catch {
            unavailable = true
        }
    }

    func save(_ next: Selection) throws {
        let data = try JSONEncoder().encode(Record(selection: next))
        try data.write(to: file, options: .atomic)
        revision = UUID()
        selection = next
        unavailable = false
    }
}
