import Foundation

/// Finds a WoW client running under Wine (Linux).
///
/// Wine maps a program's .exe file into memory, so `/proc/<pid>/maps` names the file's real
/// path, inside whatever Wine prefix it was installed to:
/// ".../drive_c/Program Files (x86)/World of Warcraft/_retail_/Wow.exe". Passing that path
/// to `WoWInstall.locate(appBundle:)` gives the install, the same as for a macOS app bundle.
public enum WineClient {
    /// The path of the first running WoW client's .exe, or nil if none is running.
    /// Processes whose maps can't be read (other users') are skipped.
    public static func executable(proc: URL = URL(fileURLWithPath: "/proc"), fileManager: FileManager = .default) -> URL? {
        let pids = ((try? fileManager.contentsOfDirectory(atPath: proc.path)) ?? []).compactMap(Int.init).sorted()
        for pid in pids {
            let maps = proc.appendingPathComponent("\(pid)/maps")
            guard let text = try? String(contentsOf: maps, encoding: .utf8) else { continue }
            if let path = text.split(separator: "\n").lazy.compactMap(mappedPath).first(where: isClient) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    /// The file path of one maps line ("address perms offset dev inode path"), if it has one.
    /// The path is the rest of the line, so it may contain spaces.
    static func mappedPath(_ line: Substring) -> String? {
        let fields = line.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
        guard fields.count == 6 else { return nil }
        let path = fields[5].trimmingCharacters(in: .whitespaces)
        return path.hasPrefix("/") ? path : nil
    }

    /// A client is a Wow*.exe in a flavour folder ("_retail_", "_classic_era_" and so on).
    static func isClient(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        let name = url.lastPathComponent.lowercased()
        let folder = url.deletingLastPathComponent().lastPathComponent
        return name.hasPrefix("wow") && name.hasSuffix(".exe") && folder.count > 2 && folder.hasPrefix("_") && folder.hasSuffix("_")
    }
}
