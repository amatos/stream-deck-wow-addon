// swift-tools-version: 6.0
import PackageDescription

let png: Target.Dependency = .product(name: "PNG", package: "swift-png")

// Builds on every platform: the strip decoder, icon extraction and the plugin link.
var products: [Product] = [
    .library(name: "StripKit", targets: ["StripKit"]),
    .library(name: "IconKit", targets: ["IconKit"]),
    .library(name: "DeckLink", targets: ["DeckLink"]),
]
var targets: [Target] = [
    // Pure decoding of the on-screen strip (docs/strip-format.md). No AppKit.
    .target(name: "StripKit"),
    // CascLib (vendored, MIT) plus a small C bridge, for reading the local WoW install.
    .target(
        name: "CascBridge",
        path: "Vendor/CascLib",
        exclude: ["LICENSE", "VERSION", "src/overwatch/cmf-key.cpp"],
        sources: ["src", "bridge"],
        publicHeadersPath: "include",
        cSettings: [
            .define("CASC_USE_SYSTEM_ZLIB"),
            .define("CASCLIB_NO_AUTO_LINK_LIBRARY"),
            .define("CASCLIB_NODEBUG"),
            .unsafeFlags(["-w"]),
        ],
        cxxSettings: [
            .define("CASC_USE_SYSTEM_ZLIB"),
            .define("CASCLIB_NO_AUTO_LINK_LIBRARY"),
            .define("CASCLIB_NODEBUG"),
            .unsafeFlags(["-w"]),
        ],
        linkerSettings: [.linkedLibrary("z")]
    ),
    // Icons: BLP decoding, install discovery, reading files by ID and the PNG cache.
    .target(name: "IconKit", dependencies: ["CascBridge", png]),
    // The helper <-> plugin protocol and the WebSocket server.
    .target(
        name: "DeckLink",
        dependencies: [
            "StripKit",
            .product(name: "NIOCore", package: "swift-nio"),
            .product(name: "NIOPosix", package: "swift-nio"),
            .product(name: "NIOHTTP1", package: "swift-nio"),
            .product(name: "NIOWebSocket", package: "swift-nio"),
        ]
    ),
    .testTarget(name: "StripKitTests", dependencies: ["StripKit", png], resources: [.copy("Fixtures")]),
    .testTarget(name: "IconKitTests", dependencies: ["IconKit", png]),
    .testTarget(name: "DeckLinkTests", dependencies: ["DeckLink"]),
]

// The rest still uses Apple frameworks (CoreGraphics, AppKit), so it builds on macOS only.
#if os(macOS)
    products += [
        .executable(name: "WoWBarsHelper", targets: ["WoWBarsHelper"]),
        .library(name: "DeckKit", targets: ["DeckKit"]),
    ]
    targets += [
        // Stream Deck key images.
        .target(name: "DeckKit", dependencies: ["StripKit"]),
        // The macOS app: capture, settings window, Dock / menu bar presentation.
        .executableTarget(
            name: "WoWBarsHelper",
            dependencies: ["StripKit", "IconKit", "DeckKit", "DeckLink"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "DeckKitTests", dependencies: ["DeckKit", "StripKit"]),
    ]
#endif

let package = Package(
    name: "WoWBarsHelper",
    platforms: [.macOS(.v15)],
    products: products,
    dependencies: [
        // PNG decoding and encoding in pure Swift, so icons and tests also work on Linux.
        .package(url: "https://github.com/tayloraswift/swift-png", from: "4.5.3"),
        // The WebSocket server, on macOS and Linux.
        .package(url: "https://github.com/apple/swift-nio", from: "2.106.1"),
    ],
    targets: targets,
    cxxLanguageStandard: .cxx17
)
