import Foundation
import Testing

@testable import IconKit

@Suite struct WineClientTests {
    static let exe = "/home/player/Games/battlenet/drive_c/Program Files (x86)/World of Warcraft/_retail_/Wow.exe"

    /// A fake /proc: one directory per pid, each with the given maps text (nil: no maps file).
    func proc(_ processes: [String: String?]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for (name, maps) in processes {
            let dir = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let maps { try maps.write(to: dir.appendingPathComponent("maps"), atomically: true, encoding: .utf8) }
        }
        return root
    }

    func line(_ path: String) -> String {
        "140000000-140001000 r--p 00000000 103:02 4456789                    \(path)"
    }

    @Test func findsTheClientInsideAWinePrefix() throws {
        let root = try proc([
            "self": nil,
            "7": line("/usr/lib/libc.so.6"),
            "4242": [line("/usr/bin/wine64-preloader"), "7ffd0000-7ffd2000 rw-p 00000000 00:00 0  [stack]", line(Self.exe)]
                .joined(separator: "\n"),
            "9000": nil,
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(WineClient.executable(proc: root)?.path == Self.exe)
    }

    @Test func findsNothingWithoutAClient() throws {
        let root = try proc(["1": line("/usr/lib/systemd/systemd"), "2": ""])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(WineClient.executable(proc: root) == nil)
        #expect(WineClient.executable(proc: root.appendingPathComponent("missing")) == nil)
    }

    @Test func recognisesClientsByNameAndFlavourFolder() {
        #expect(WineClient.isClient("/x/World of Warcraft/_classic_era_/WowClassic.exe"))
        #expect(WineClient.isClient("/x/World of Warcraft/_ptr_/WowT.exe"))
        #expect(!WineClient.isClient("/x/Battle.net/Battle.net.exe"))
        #expect(!WineClient.isClient("/x/World of Warcraft/Wow.exe"))
        #expect(!WineClient.isClient("/x/World of Warcraft/__/Wow.exe"))
        #expect(!WineClient.isClient("/x/World of Warcraft/_retail_/Wow.dll"))
    }

    @Test func readsPathsWithSpacesAndSkipsAnonymousMappings() {
        #expect(WineClient.mappedPath(Substring(line(Self.exe))) == Self.exe)
        #expect(WineClient.mappedPath("7ffd0000-7ffd2000 rw-p 00000000 00:00 0  [stack]") == nil)
        #expect(WineClient.mappedPath("7ffd0000-7ffd2000 rw-p 00000000 00:00 0") == nil)
    }

    @Test func theExecutableLocatesTheInstall() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("_retail_"), withIntermediateDirectories: true)
        try "Branch!STRING:0|Active!DEC:1|Version!STRING:0|Product!STRING:0\nus|1|11.2.7.65000|wow\n"
            .write(to: root.appendingPathComponent(".build.info"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: root) }

        let install = try #require(WoWInstall.locate(appBundle: root.appendingPathComponent("_retail_/Wow.exe")))
        #expect(install.root.path == root.path)
        #expect(install.product == "wow")
        #expect(install.version == "11.2.7.65000")
    }
}
