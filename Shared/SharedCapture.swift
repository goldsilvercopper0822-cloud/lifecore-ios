import Foundation

struct SharedCapture: Codable, Identifiable {
    let id: UUID
    let text: String
    let link: URL?
    let image: Data?

    var suggestedTitle: String {
        let firstLine = text.split(whereSeparator: \.isNewline).first
        return String(firstLine?.prefix(120) ?? Substring(link?.host ?? "共有した写真"))
    }

    private static var directory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSchedule.group)?
            .appendingPathComponent("shared-task-captures", isDirectory: true)
    }

    static func save(_ capture: Self) throws {
        guard let directory else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(capture).write(to: directory.appendingPathComponent(capture.id.uuidString), options: [.atomic])
    }

    static func read(_ id: UUID) -> Self? {
        guard let file = directory?.appendingPathComponent(id.uuidString),
              let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static func pending(excluding assignedIDs: Set<UUID>) -> [Self] {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory,
                                                                        includingPropertiesForKeys: nil) else { return [] }
        return files.compactMap { UUID(uuidString: $0.lastPathComponent) }
            .filter { !assignedIDs.contains($0) }
            .sorted { $0.uuidString < $1.uuidString }
            .compactMap(read)
    }

    static func remove(_ id: UUID) {
        guard let file = directory?.appendingPathComponent(id.uuidString) else { return }
        try? FileManager.default.removeItem(at: file)
    }
}
