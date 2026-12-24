import Foundation

struct LogFolderStore {
    private static let pathKey = "PORTIX.logFolderPath.v1"
    private static let bookmarkKey = "PORTIX.logFolderBookmark.v1"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load(defaultURL: URL) -> URL {
        if let bookmarkData = defaults.data(forKey: Self.bookmarkKey) {
            var isStale = false
            if let resolved = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                let scopedAccess = resolved.startAccessingSecurityScopedResource()
                let directoryExists = isDirectory(resolved)
                if scopedAccess {
                    resolved.stopAccessingSecurityScopedResource()
                }
                guard directoryExists else {
                    clear()
                    return defaultURL
                }
                if isStale {
                    try? save(resolved)
                }
                return resolved
            }
        }

        if let path = defaults.string(forKey: Self.pathKey) {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            if isDirectory(url) {
                return url
            }
        }

        clear()
        return defaultURL
    }

    func save(_ url: URL) throws {
        let scopedAccess = url.startAccessingSecurityScopedResource()
        defer {
            if scopedAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }
        do {
            let bookmark = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            defaults.set(bookmark, forKey: Self.bookmarkKey)
            defaults.set(url.path, forKey: Self.pathKey)
        } catch {
            if scopedAccess {
                throw error
            }
            // Non-sandboxed local builds can access the selected directory
            // directly even when a security-scoped bookmark is unavailable.
            defaults.removeObject(forKey: Self.bookmarkKey)
            defaults.set(url.path, forKey: Self.pathKey)
        }
    }

    func clear() {
        defaults.removeObject(forKey: Self.pathKey)
        defaults.removeObject(forKey: Self.bookmarkKey)
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(
            atPath: url.path,
            isDirectory: &isDirectory
        ) && isDirectory.boolValue
    }
}
