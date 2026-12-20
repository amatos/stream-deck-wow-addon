import CascBridge
import Foundation
import PNG

/// Reads files by FileDataID from a local install through CascLib.
public final class CascStorage {
    public struct Failure: Error, Equatable {
        public var code: Int32
    }

    private let handle: OpaquePointer

    public init(path: String) throws {
        var error: Int32 = 0
        guard let h = casc_bridge_open(path, &error) else { throw Failure(code: error) }
        handle = h
    }

    deinit { casc_bridge_close(handle) }

    public func read(fileDataID: UInt32) throws -> Data {
        var bytes: UnsafeMutablePointer<UInt8>?
        var size = 0
        let code = casc_bridge_read(handle, fileDataID, &bytes, &size)
        guard code == 0, let bytes else { throw Failure(code: code) }
        defer { casc_bridge_free(bytes) }
        return Data(bytes: bytes, count: size)
    }
}

/// Extracts icons from the install on demand and caches them as PNG files,
/// one folder per client version. Thread-safe; calls block while extracting.
public final class IconStore: @unchecked Sendable {
    public let install: WoWInstall
    public let directory: URL

    private let lock = NSLock()
    private var storage: CascStorage?
    private var failed: Set<Int> = []
    private let openStorage: (WoWInstall) throws -> (UInt32) throws -> Data

    /// `cacheRoot` holds one subfolder per client version.
    public init(
        install: WoWInstall, cacheRoot: URL,
        reader: ((WoWInstall) throws -> (UInt32) throws -> Data)? = nil
    ) {
        self.install = install
        directory = cacheRoot.appendingPathComponent("\(install.product)-\(install.version)", isDirectory: true)
        openStorage =
            reader ?? { install in
                let storage = try CascStorage(path: install.storagePath)
                return { try storage.read(fileDataID: $0) }
            }
    }

    private var readFile: ((UInt32) throws -> Data)?

    public func cachedURL(for id: Int) -> URL {
        directory.appendingPathComponent("\(id).png")
    }

    /// Returns the PNG for an icon, extracting it first if needed. Nil when the icon
    /// cannot be read or decoded (failures are remembered and not retried).
    public func png(for id: Int) -> URL? {
        guard id > 0 else { return nil }
        let url = cachedURL(for: id)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        lock.lock()
        defer { lock.unlock() }
        if failed.contains(id) { return nil }
        if FileManager.default.fileExists(atPath: url.path) { return url }
        do {
            if readFile == nil { readFile = try openStorage(install) }
            let image = try BLP.decode(try readFile!(UInt32(id)))
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try PNGFile.write(image, to: url)
            return url
        } catch {
            failed.insert(id)
            return nil
        }
    }

    /// The icon's pixels, extracting it first if needed. For renderers without an image
    /// framework of their own (DeckCairo on Linux).
    public func image(for id: Int) -> RGBAImage? {
        guard let url = png(for: id), let image = try? PNG.Image.decompress(path: url.path) else { return nil }
        let rgba = image.unpack(as: PNG.RGBA<UInt8>.self)
        return RGBAImage(width: image.size.x, height: image.size.y, pixels: rgba.flatMap { [$0.r, $0.g, $0.b, $0.a] })
    }
}

enum PNGFile {
    /// Writes an RGBA image as a PNG file.
    static func write(_ image: RGBAImage, to url: URL) throws {
        try Data(image.png()).write(to: url)
    }
}

extension RGBAImage {
    /// The image encoded as PNG.
    public func png() throws -> [UInt8] {
        let rgba = stride(from: 0, to: pixels.count, by: 4).map {
            PNG.RGBA(pixels[$0], pixels[$0 + 1], pixels[$0 + 2], pixels[$0 + 3])
        }
        let image = PNG.Image(
            packing: rgba, size: (x: width, y: height),
            layout: .init(format: .rgba8(palette: [], fill: nil)))
        var bytes = Bytes()
        try image.compress(stream: &bytes)
        return bytes.data
    }

    private struct Bytes: PNG.BytestreamDestination {
        var data: [UInt8] = []
        mutating func write(_ buffer: [UInt8]) -> Void? { data += buffer }
    }
}
