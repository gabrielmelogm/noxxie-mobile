// swift-tools-version: 6.0

import PackageDescription

// `NOXXIE_KIT_ONLY=1` deixa o app de fora para testar o NoxxieKit no Linux,
// onde não há SwiftUI (veja scripts/test.sh). Não dá para usar `#if os(Linux)`:
// o xtool também lê este arquivo no Linux, ao compilar para o iPhone.
let kitOnly = Context.environment["NOXXIE_KIT_ONLY"] == "1"

let appTarget: [Target] = kitOnly ? [] : [
    // O app SwiftUI. Só compila com o SDK do iOS (`xtool dev`).
    .target(
        name: "Noxxie",
        dependencies: [
            "NoxxieKit",
            // Chamadas de voz: o mesmo WebRTC do Chrome, como xcframework.
            .product(name: "WebRTC", package: "WebRTC"),
        ],
        resources: [.process("Localization")]
    ),
]

let appDependencies: [Package.Dependency] = kitOnly ? [] : [
    .package(url: "https://github.com/stasel/WebRTC", exact: "159.0.0"),
]

let package = Package(
    name: "Noxxie",
    defaultLocalization: "pt",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: kitOnly ? [] : [
        // O xtool exige exatamente um produto library: o app.
        .library(
            name: "Noxxie",
            targets: ["Noxxie"]
        ),
    ],
    dependencies: appDependencies,
    targets: [
        // Só Foundation: modelos, REST e realtime. Compila e testa no Linux,
        // sem o SDK do iOS (`swift test`).
        .target(name: "NoxxieKit"),
        .testTarget(
            name: "NoxxieKitTests",
            dependencies: ["NoxxieKit"]
        ),
    ] + appTarget
)
