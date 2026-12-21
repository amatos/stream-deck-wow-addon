// swift-tools-version: 6.0
import PackageDescription

let png: Target.Dependency = .product(name: "PNG", package: "swift-png")
let crypto: [Target.Dependency] = ["Crypto", "CryptoExtras"].map { .product(name: $0, package: "swift-crypto") }
let nio: [Target.Dependency] = ["NIOCore", "NIOPosix", "NIOHTTP1", "NIOWebSocket"].map {
    .product(name: $0, package: "swift-nio")
}

// On Linux zlib comes through pkg-config, which also finds it outside /usr (as on NixOS).
// On macOS it is in the SDK.
#if os(Linux)
    let zlib: [Target.Dependency] = ["CZlib"]
#else
    let zlib: [Target.Dependency] = []
#endif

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
        dependencies: zlib,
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
    .target(name: "DeckLink", dependencies: ["StripKit"] + nio + crypto),
    .testTarget(name: "StripKitTests", dependencies: ["StripKit", png], resources: [.copy("Fixtures")]),
    .testTarget(name: "IconKitTests", dependencies: ["IconKit", png]),
    .testTarget(name: "DeckLinkTests", dependencies: ["DeckLink", "StripKit"] + nio + crypto),
]

#if os(Linux)
    products += [
        .library(name: "DeckCairo", targets: ["DeckCairo"]),
        .library(name: "X11Capture", targets: ["X11Capture"]),
        .library(name: "UInputKeys", targets: ["UInputKeys"]),
        .library(name: "AvahiAdvertiser", targets: ["AvahiAdvertiser"]),
        .executable(name: "wowbars-helper", targets: ["WoWBarsLinux"]),
    ]
    targets += [
        // The system Cairo library. Text goes through Cairo's fontconfig and FreeType backends.
        .systemLibrary(name: "CZlib", pkgConfig: "zlib", providers: [.apt(["zlib1g-dev"])]),
        .systemLibrary(name: "CCairo", pkgConfig: "cairo", providers: [.apt(["libcairo2-dev"])]),
        // Stream Deck key images on Linux, drawn with Cairo to match DeckKit.
        .target(name: "DeckCairo", dependencies: ["CCairo", "DeckLink", "IconKit"]),
        .testTarget(name: "DeckCairoTests", dependencies: ["DeckCairo", "DeckLink", "IconKit", "StripKit", png]),
        // libxcb and its MIT-SHM extension, for window capture on X11 and XWayland.
        .systemLibrary(name: "CXCB", pkgConfig: "xcb-shm", providers: [.apt(["libxcb-shm0-dev"])]),
        // Captures WoW's window on X11 and XWayland.
        .target(name: "X11Capture", dependencies: ["CXCB", "StripKit"]),
        .testTarget(name: "X11CaptureTests", dependencies: ["X11Capture", "CXCB", "StripKit", png]),
        // A virtual keyboard on /dev/uinput, for sending the bindings to WoW. The uinput ioctls
        // are C macros, so a small C target wraps them.
        .target(name: "CUInput"),
        .target(name: "UInputKeys", dependencies: ["CUInput", "StripKit"]),
        .testTarget(name: "UInputKeysTests", dependencies: ["UInputKeys", "StripKit"]),
        // Avahi's client library, for advertising the helper over mDNS in network mode. Avahi's
        // .pc files add -D_REENTRANT, which glibc ignores; SwiftPM drops it and warns
        // "prohibited flag(s)" (swiftlang/swift-package-manager#10604, fix proposed in #10609).
        .systemLibrary(name: "CAvahi", pkgConfig: "avahi-client", providers: [.apt(["libavahi-client-dev"])]),
        .target(name: "AvahiAdvertiser", dependencies: ["CAvahi", "DeckLink"]),
        .testTarget(name: "AvahiAdvertiserTests", dependencies: ["AvahiAdvertiser"]),
        // The Linux helper: headless, run from a terminal or as a systemd user service.
        .executableTarget(
            name: "WoWBarsLinux",
            dependencies: [
                "StripKit", "IconKit", "DeckLink", "DeckCairo", "X11Capture", "UInputKeys", "AvahiAdvertiser",
            ]
        ),
        .testTarget(name: "WoWBarsLinuxTests", dependencies: ["WoWBarsLinux", "DeckLink", "StripKit"]),
    ]
#endif

// The rest still uses Apple frameworks (CoreGraphics, AppKit), so it builds on macOS only.
#if os(macOS)
    products += [
        .executable(name: "WoWBarsHelper", targets: ["WoWBarsHelper"]),
        .library(name: "DeckKit", targets: ["DeckKit"]),
        .library(name: "BonjourAdvertiser", targets: ["BonjourAdvertiser"]),
    ]
    targets += [
        // Stream Deck key images, drawn with CoreGraphics and CoreText.
        .target(name: "DeckKit", dependencies: ["DeckLink"]),
        // Advertises the helper over mDNS (Bonjour) in network mode.
        .target(name: "BonjourAdvertiser", dependencies: ["DeckLink"]),
        .testTarget(name: "BonjourAdvertiserTests", dependencies: ["BonjourAdvertiser", "DeckLink"]),
        // Serves the plugin on this computer or the network, and the network-mode settings.
        .target(name: "HelperNetwork", dependencies: ["DeckLink", "BonjourAdvertiser"]),
        .testTarget(name: "HelperNetworkTests", dependencies: ["HelperNetwork", "DeckLink"]),
        // The macOS app: capture, settings window, Dock / menu bar presentation.
        .executableTarget(
            name: "WoWBarsHelper",
            dependencies: ["StripKit", "IconKit", "DeckKit", "DeckLink", "HelperNetwork"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "DeckKitTests", dependencies: ["DeckKit", "DeckLink", "StripKit"]),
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
        // HMAC-SHA256 and scrypt for protocol version 2, on macOS and Linux.
        .package(url: "https://github.com/apple/swift-crypto", from: "5.4.0"),
    ],
    targets: targets,
    cxxLanguageStandard: .cxx17
)
