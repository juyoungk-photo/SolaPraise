// swift-tools-version:5.9
//
//  ScoreKit — reads the chords and the structure of a score page.
//
//  Used by SolaPraise only for now. The Tools/ checks and benches on the
//  Mac compile these sources directly with swiftc (see each tool's header),
//  so every file here must also build without the package around it.
//
//  Build it with Xcode (the app, or `xcodebuild -scheme ScoreKit-Package`).
//  `swift build` on the command line does not compile the .mlpackage
//  resource: it takes the model.mlmodel inside for the model (Xcode 27.2).
//

import PackageDescription

let package = Package(
    name: "ScoreKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ScoreKitCore", targets: ["ScoreKitCore"]),
        .library(name: "ScoreKitReader", targets: ["ScoreKitReader"]),
        .library(name: "ScoreKitViewer", targets: ["ScoreKitViewer"]),
        .library(name: "ScoreKitSync", targets: ["ScoreKitSync"]),
    ],
    targets: [
        // Chord text: grammar, spelling, transposition; lyric spacing.
        .target(name: "ScoreKitCore"),
        // Reading a page: staves, the learned chord reader and its model,
        // the chart's systems and words, and the ChordPro sheet made of them.
        .target(
            name: "ScoreKitReader",
            dependencies: ["ScoreKitCore"],
            resources: [.process("Resources/ChordStripModel.mlpackage")]
        ),
        .target(name: "ScoreKitViewer", dependencies: ["ScoreKitCore"]),
        .target(name: "ScoreKitSync", dependencies: ["ScoreKitCore"]),
    ]
)
