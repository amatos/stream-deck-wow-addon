import Foundation

/// Finds a WoW client running under Wine (Linux).
///
/// Wine (and Proton) start the client with its Windows path as the first command-line
/// argument ("C:\...\_retail_\Wow.exe") and its working directory set to the flavour folder,
/// so `/proc/<pid>/cwd` is the real folder inside the Wine prefix:
/// ".../drive_c/Program Files (x86)/World of Warcraft/_retail_". Joining the two gives the
/// client's path, and `WoWInstall.locate(appBundle:)` finds the install from it, the same as
/// for a macOS app bundle. (`/proc/<pid>/maps` doesn't help: Proton doesn't map the .exe as a
/// file.)
public enum WineClient {
    /// The path of the first running WoW client's .exe, or nil if none is running.
    /// Processes that can't be read (other users') are skipped.
    public static func executable(proc: URL = URL(fileURLWithPath: "/proc"), fileManager: FileManager = .default) -> URL? {
        let pids = ((try? fileManager.contentsOfDirectory(atPath: proc.path)) ?? []).compactMap(Int.init).sorted()
        for pid in pids {
            let dir = proc.appendingPathComponent(String(pid))
            guard let cmdline = try? Data(contentsOf: dir.appendingPathComponent("cmdline")),
                let name = executableName(cmdline),
                let cwd = try? fileManager.destinationOfSymbolicLink(atPath: dir.appendingPathComponent("cwd").path)
            else { continue }
            let path = URL(fileURLWithPath: cwd).appendingPathComponent(name).path
            if isClient(path), fileManager.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
        }
        return nil
    }

    /// The file name of the program, from the first NUL-separated argument. Wine passes a
    /// Windows path, so both separators count.
    static func executableName(_ cmdline: Data) -> String? {
        guard let first = cmdline.split(separator: 0, omittingEmptySubsequences: false).first,
            let arg = String(bytes: first, encoding: .utf8),
            let name = arg.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last
        else { return nil }
        return String(name)
    }

    /// A client is a Wow*.exe in a flavour folder ("_retail_", "_classic_era_" and so on).
    static func isClient(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        let name = url.lastPathComponent.lowercased()
        let folder = url.deletingLastPathComponent().lastPathComponent
        return name.hasPrefix("wow") && name.hasSuffix(".exe") && folder.count > 2 && folder.hasPrefix("_") && folder.hasSuffix("_")
    }
}
