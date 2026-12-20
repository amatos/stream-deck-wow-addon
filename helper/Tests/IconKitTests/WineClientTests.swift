import Foundation
import Testing

@testable import IconKit

@Suite struct WineClientTests {
    /// A temporary folder holding a fake /proc and a fake WoW install
    /// (".../World of Warcraft/_retail_/Wow.exe" with a .build.info).
    struct Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var proc: URL { root.appendingPathComponent("proc") }
        var install: URL { root.appendingPathComponent("drive_c/Program Files (x86)/World of Warcraft") }
        var flavour: String { install.appendingPathComponent("_retail_").path }
        var exe: String { flavour + "/Wow.exe" }

        init() throws {
            try FileManager.default.createDirectory(atPath: flavour, withIntermediateDirectories: true)
            try Data().write(to: URL(fileURLWithPath: exe))
            try "Branch!STRING:0|Active!DEC:1|Version!STRING:0|Product!STRING:0\nus|1|11.2.7.65000|wow\n"
                .write(to: install.appendingPathComponent(".build.info"), atomically: true, encoding: .utf8)
            try FileManager.default.createDirectory(at: proc, withIntermediateDirectories: true)
        }

        /// Adds /proc/<pid> with a NUL-separated cmdline file and a cwd symlink (either may be left out).
        func add(_ pid: String, cmdline: [String]? = nil, cwd: String? = nil) throws {
            let dir = proc.appendingPathComponent(pid)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let cmdline {
                try Data(cmdline.map { $0 + "\0" }.joined().utf8).write(to: dir.appendingPathComponent("cmdline"))
            }
            if let cwd {
                try FileManager.default.createSymbolicLink(
                    atPath: dir.appendingPathComponent("cwd").path, withDestinationPath: cwd)
            }
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    static let windowsExe = #"C:\Program Files (x86)\World of Warcraft\_retail_\Wow.exe"#

    @Test func findsTheClientInsideAWinePrefix() throws {
        let f = try Fixture()
        defer { f.remove() }
        try f.add("self", cmdline: ["zsh"], cwd: "/")
        try f.add("7", cmdline: ["/usr/lib/systemd/systemd"], cwd: "/")
        try f.add("9000")
        // Proton's voice proxy runs from the flavour folder, but its .exe lives in Utils.
        try f.add("4100", cmdline: ["./Utils/WowVoiceProxy.exe"], cwd: f.flavour)
        #expect(WineClient.executable(proc: f.proc) == nil)

        try f.add("4242", cmdline: [Self.windowsExe, "-launcherlogin", "-uid", "wow"], cwd: f.flavour)
        #expect(WineClient.executable(proc: f.proc)?.path == f.exe)
    }

    @Test func findsNothingWithoutAClient() throws {
        let f = try Fixture()
        defer { f.remove() }
        try f.add("1", cmdline: ["/usr/lib/systemd/systemd"], cwd: "/")
        try f.add("2", cmdline: [])
        #expect(WineClient.executable(proc: f.proc) == nil)
        #expect(WineClient.executable(proc: f.root.appendingPathComponent("missing")) == nil)
    }

    @Test func readsTheProgramNameFromWindowsAndUnixPaths() {
        #expect(WineClient.executableName(Data((Self.windowsExe + "\0-uid\0wow\0").utf8)) == "Wow.exe")
        #expect(WineClient.executableName(Data("./Utils/WowVoiceProxy.exe\0".utf8)) == "WowVoiceProxy.exe")
        #expect(WineClient.executableName(Data()) == nil)
    }

    @Test func recognisesClientsByNameAndFlavourFolder() {
        #expect(WineClient.isClient("/x/World of Warcraft/_classic_era_/WowClassic.exe"))
        #expect(WineClient.isClient("/x/World of Warcraft/_ptr_/WowT.exe"))
        #expect(!WineClient.isClient("/x/Battle.net/Battle.net.exe"))
        #expect(!WineClient.isClient("/x/World of Warcraft/Wow.exe"))
        #expect(!WineClient.isClient("/x/World of Warcraft/__/Wow.exe"))
        #expect(!WineClient.isClient("/x/World of Warcraft/_retail_/Wow.dll"))
    }

    @Test func theExecutableLocatesTheInstall() throws {
        let f = try Fixture()
        defer { f.remove() }
        let install = try #require(WoWInstall.locate(appBundle: URL(fileURLWithPath: f.exe)))
        #expect(install.root.path == f.install.path)
        #expect(install.product == "wow")
        #expect(install.version == "11.2.7.65000")
    }
}
