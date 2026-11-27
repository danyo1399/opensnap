import Foundation

public enum OutputLocation {
    /// The user's Desktop — where captures go unless configured otherwise.
    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
    }

    /// Returns `directory/baseName.ext`, or `directory/baseName (2).ext` etc. if that already exists.
    public static func uniqueURL(
        in directory: URL,
        baseName: String,
        fileExtension: String,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL {
        var candidate = directory.appendingPathComponent(baseName).appendingPathExtension(fileExtension)
        var counter = 2
        while fileExists(candidate) {
            candidate = directory
                .appendingPathComponent("\(baseName) (\(counter))")
                .appendingPathExtension(fileExtension)
            counter += 1
        }
        return candidate
    }
}
