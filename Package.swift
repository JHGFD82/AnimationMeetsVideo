// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "AnimationMeetsVideo",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .executable(
            name: "AnimationMeetsVideo",
            targets: ["AnimationMeetsVideo"]
        )
    ],
    targets: [
        .executableTarget(
            name: "AnimationMeetsVideo",
            path: "Sources/AnimationMeetsVideo",
            // The effect packages that ship with the app, copied as they
            // are: their Metal is compiled by Core Image at run time. And
            // the Python helper's code (docs/python-scripting.md), which
            // the interpreter reads from there. And the art behind the
            // designers (docs/designer-backdrops.md).
            resources: [.copy("Resources/Effects"), .copy("Resources/Python"), .copy("Resources/Backdrops")]
        ),
        .testTarget(
            name: "AnimationMeetsVideoTests",
            dependencies: ["AnimationMeetsVideo"],
            // Read by LookReferenceTests from beside its source, the
            // helper's own Python tests, which PythonHelperTests runs, and
            // sound files tests read from `TestFixtures`.
            exclude: ["Rendering/LookReferences", "Scripting/Python", "Support/Fixtures"]
        )
    ]
)
