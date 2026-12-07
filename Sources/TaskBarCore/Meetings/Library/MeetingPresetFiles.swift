import Foundation

/// The copies of files that presets keep, under the app's support folder: `Meeting Presets/<id>/<name>`.
public enum MeetingPresetFiles {
    private static let folderName = "Meeting Presets"

    /// Copies `url` into the preset's folder, so the preset keeps working when the original moves
    /// or is deleted. A name already taken there gets a number (`Brief 2.pdf`).
    public static func store(_ url: URL, presetID: UUID, supportDirectory: URL) throws -> PresetFile {
        let fileManager = FileManager.default
        let directory = directory(for: presetID, supportDirectory: supportDirectory)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        var name = url.lastPathComponent
        var target = directory.appendingPathComponent(name)
        var attempt = 2
        while fileManager.fileExists(atPath: target.path) {
            let base = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension
            name = ext.isEmpty ? "\(base) \(attempt)" : "\(base) \(attempt).\(ext)"
            target = directory.appendingPathComponent(name)
            attempt += 1
        }
        try fileManager.copyItem(at: url, to: target)
        return PresetFile(name: url.lastPathComponent, storedPath: "\(folderName)/\(presetID.uuidString)/\(name)")
    }

    /// Deletes one stored copy.
    public static func remove(_ file: PresetFile, supportDirectory: URL) {
        // Only inside the presets' own folder: the path comes from a file anyone can edit.
        let url = supportDirectory.appendingPathComponent(file.storedPath).standardizedFileURL
        let root = supportDirectory.appendingPathComponent(folderName, isDirectory: true).standardizedFileURL
        guard url.path.hasPrefix(root.path + "/") else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Deletes every copy a preset kept, with the folder they were in.
    public static func removeAll(of presetID: UUID, supportDirectory: URL) {
        try? FileManager.default.removeItem(at: directory(for: presetID, supportDirectory: supportDirectory))
    }

    private static func directory(for presetID: UUID, supportDirectory: URL) -> URL {
        supportDirectory
            .appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent(presetID.uuidString, isDirectory: true)
    }
}
