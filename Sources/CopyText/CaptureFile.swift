import Foundation

/// The picture `screencapture` writes. It exists only until it is read into memory, before recognition starts;
/// whatever a crash or a forced quit leaves behind is deleted at the next launch.
enum CaptureFile {
    private static let temporary = FileManager.default.temporaryDirectory
    private static let folder = temporary.appendingPathComponent("copytext-capture", isDirectory: true)

    static func prepare() throws -> URL {
        deleteAll()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        return folder.appendingPathComponent("capture.png")
    }

    /// The picture's bytes, or nil when nothing was captured. The file is gone afterwards either way.
    static func take(_ url: URL) -> Data? {
        defer { deleteAll() }
        return try? Data(contentsOf: url)
    }

    /// Also matches the `copytext-<UUID>.png` files of earlier versions.
    static func deleteAll() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? []
        for name in names where name.hasPrefix("copytext-") {
            do {
                try FileManager.default.removeItem(at: temporary.appendingPathComponent(name))
            } catch {
                Log.write("could not delete \(name): \(error.localizedDescription)")
            }
        }
    }
}
