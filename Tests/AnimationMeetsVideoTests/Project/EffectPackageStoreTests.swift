import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct EffectPackageStoreTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "amv-effect-packages-\(UUID().uuidString)", directoryHint: .isDirectory)

    /// A package using every kind of control, an Amount and a filter after.
    private var glow: [String: Any] {
        [
            "formatVersion": 1, "id": "com.example.glow", "version": 2, "name": "Glow", "category": "recolor",
            "symbol": "sparkles",
            "kernel": ["file": "kernel.metal", "function": "exGlow", "type": "general"],
            "controls": [
                ["id": "radius", "name": "Radius", "type": "number", "default": 8, "range": [0, 200], "unit": "px"],
                ["id": "speed", "name": "Speed", "type": "number", "default": 0, "range": [-20, 20], "unit": "/s", "rate": true],
                ["id": "tint", "name": "Tint", "type": "color", "default": [1, 0.8, 0.4]],
                ["id": "middle", "name": "Center", "type": "point"],
                ["id": "gains", "name": "Gains", "type": "vector", "components": ["Low", "High"], "default": [1, 1], "range": [0, 4]],
                [
                    "id": "mode", "name": "Mode", "type": "choice", "default": "soft",
                    "options": [["id": "soft", "name": "Soft"], ["id": "hard", "name": "Hard"]],
                ],
            ],
            "amount": true,
            "arguments": ["radius * scale", "fract(speed * seconds)", "tint", "center(middle)", "gains", "index(mode)"],
            "reach": "radius * scale + 1", "input": "clamped",
            "after": [["filter": "CIBloom", "when": "radius > 0", "parameters": ["inputRadius": "radius * scale", "inputIntensity": "0.5"]]],
        ]
    }

    private let kernel = """
    extern "C" [[stitchable]] float4 exGlow(coreimage::sampler s, float space, float radius, float phase, float4 tint,
        float2 middle, float2 gains, float mode, float amount) { return s.sample(s.coord()); }
    """

    @discardableResult
    private func write(_ manifest: [String: Any], named name: String = "Glow.amveffect") throws -> URL {
        try writeEffectPackage(manifest, kernel: kernel, in: folder, named: name)
    }

    private func problem(_ manifest: [String: Any], builtIn: Bool = false) throws -> String? {
        let url = try write(manifest)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            _ = try EffectPackageStore.read(url, builtIn: builtIn)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @Test func aPackageBecomesAnEffectWithItsControls() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let package = try EffectPackageStore.read(try write(glow))
        #expect(package.id == "com.example.glow" && package.version == 2)
        #expect(package.kernelType == .general && package.kernelFunction == "exGlow" && package.kernelSource == kernel)
        #expect(package.edges == .clamped)

        let definition = package.definition
        #expect(definition.name == "Glow" && definition.category == .recolor && definition.systemImage == "sparkles")
        #expect(definition.controlKinds.map(\.savedName) == ["radius", "speed", "tint", "middle", "gains", "mode", "amount"])
        // Amount is the shared one, which the renderer mixes by.
        #expect(definition.controlKinds.last == .amount)

        let controls = Dictionary(uniqueKeysWithValues: package.controls.map { ($0.kind.savedName, $0) })
        #expect(controls["radius"]?.kind.rawValue == "com.example.glow/radius")
        #expect(controls["radius"]?.defaultValues == [8] && controls["radius"]?.unit == " px" && controls["radius"]?.range == 0...200)
        #expect(controls["speed"]?.dragStep == 0.01)
        #expect(package.rateControls == [controls["speed"]!.kind])
        // A color gets an alpha of 1.
        #expect(controls["tint"]?.isColor == true && controls["tint"]?.defaultValues == [1, 0.8, 0.4, 1])
        #expect(controls["middle"]?.defaultValues == [0, 0] && controls["middle"]?.componentNames == ["Δx", "Δy"])
        // A point is a handle in the viewer, unless it says otherwise.
        #expect(controls["middle"]?.isPoint == true && controls["middle"]?.showsViewerHandle == true)
        #expect(controls["gains"]?.isPoint == false)
        #expect(controls["gains"]?.componentNames == ["Low", "High"])
        #expect(controls["mode"]?.choiceOptions.map(\.id) == ["soft", "hard"] && controls["mode"]?.defaultChoice == "soft")

        #expect(package.arguments.map(\.type) == [.number, .number, .vector(4), .vector(2), .vector(2), .number])
        #expect(package.reach?.text == "radius * scale + 1")
        #expect(package.after.map(\.name) == ["CIBloom"])
        #expect(package.after[0].parameters.map(\.key) == ["inputIntensity", "inputRadius"])
    }

    @Test func aPointCanLeaveOutItsViewerHandle() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var manifest = glow
        var controls = manifest["controls"] as! [[String: Any]]
        controls[3]["handle"] = false
        manifest["controls"] = controls
        let package = try EffectPackageStore.read(try write(manifest))
        let middle = try #require(package.controls.first { $0.kind.savedName == "middle" })
        #expect(middle.isPoint && !middle.showsViewerHandle)
        // Only a point takes the key.
        controls[0]["handle"] = false
        manifest["controls"] = controls
        #expect(try problem(manifest) != nil)
    }

    @Test func aVectorOfTwoCanBeLinkable() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var manifest = glow
        var controls = manifest["controls"] as! [[String: Any]]
        controls[4]["linkable"] = true
        manifest["controls"] = controls
        let package = try EffectPackageStore.read(try write(manifest))
        #expect(package.controls.first { $0.kind.savedName == "gains" }?.isLinkable == true)
        #expect(package.controls.first { $0.kind.savedName == "radius" }?.isLinkable == false)
        // Three numbers have no proportion to keep.
        controls[4]["components"] = ["Low", "Middle", "High"]
        controls[4]["default"] = [0, 0, 0]
        manifest["controls"] = controls
        #expect(try problem(manifest)?.contains("linkable") == true)
    }

    @Test func packagesAreInstalledAfterTheBuiltInEffects() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let package = try EffectPackageStore.read(try write(glow))
        var copy = glow
        copy["id"] = "posterize"
        let clash = try EffectPackageStore.read(try write(copy, named: "Posterize.amveffect"), builtIn: true)
        let registry = EffectRegistry.withBuiltIns([package, package, clash])

        #expect(registry.effects.count == EffectRegistry.builtIn.effects.count + 1)
        #expect(registry.effects.last?.package?.id == "com.example.glow")
        // A taken ID is refused, whether a built-in effect's (Posterize ships
        // as a package) or another package's, and the effect that has it is
        // kept.
        #expect(registry.problems.map(\.message) == [
            "An effect called \"com.example.glow\" is already installed.", "An effect called \"posterize\" is already installed.",
        ])
        #expect(registry.effect(named: "posterize")?.package?.url == EffectKind.posterize.definition.package?.url)

        EffectRegistry.$override.withValue(registry) {
            let kind = EffectKind(rawValue: "com.example.glow")
            #expect(kind == package.kind)
            #expect(EffectKind.all.contains(package.kind))
            #expect(kind?.name == "Glow")
            #expect(kind?.controlKinds.first?.name == "Radius")
        }
        #expect(EffectKind(rawValue: "com.example.glow") == nil)
    }

    @Test func problemsSayWhereTheyAre() throws {
        func changed(_ change: (inout [String: Any]) -> Void) -> [String: Any] {
            var manifest = glow
            change(&manifest)
            return manifest
        }
        func control(_ index: Int, _ key: String, _ value: Any) -> [String: Any] {
            changed {
                var controls = $0["controls"] as! [[String: Any]]
                controls[index][key] = value
                $0["controls"] = controls
            }
        }
        func filter(_ key: String, _ value: Any) -> [String: Any] {
            changed {
                var after = $0["after"] as! [[String: Any]]
                after[0][key] = value
                $0["after"] = after
            }
        }
        let cases: [([String: Any], String)] = [
            (changed { $0["id"] = "glow" }, "The ID \"glow\" needs a dot, as in \"com.example.glow\" at id."),
            (changed { $0["id"] = "com..glow" }, "\"com..glow\" isn't a valid ID: use letters, digits and hyphens, in parts joined by dots at id."),
            (changed { $0["colour"] = "red" }, "Unknown key \"colour\" at the top level of the file."),
            (changed { $0["category"] = "sparkle" }, "Unknown category \"sparkle\" at category."),
            (changed { $0["arguments"] = ["radius", "spped"] }, "Unknown name \"spped\" at arguments[1]."),
            (changed { $0["kernel"] = ["file": "missing.metal", "function": "exGlow", "type": "general"] },
             "The package has no file \"missing.metal\" at kernel.file."),
            (changed { $0["kernel"] = ["file": "../kernel.metal", "function": "exGlow", "type": "general"] },
             "\"../kernel.metal\" isn't a file in the package at kernel.file."),
            (changed { $0["kernel"] = ["file": "kernel.metal", "function": "exBlur", "type": "general"] },
             "kernel.metal has no function \"exBlur\" at kernel.function."),
            (changed { $0["arguments"] = ["radius * scale", "fract(speed * seconds)", "tint", "center(middle)", "gains"] },
             "exGlow takes 9 parameters, but is given 8: its picture, the color space, 5 arguments and Amount at arguments."),
            // Only the whole name, called, is the function.
            (changed { $0["kernel"] = ["file": "kernel.metal", "function": "exGlo", "type": "general"] },
             "kernel.metal has no function \"exGlo\" at kernel.function."),
            (changed { $0["kernel"] = ["file": "kernel.metal", "function": "exGlow", "type": "color"]; $0["input"] = nil },
             "A color kernel reads only its own pixel, so it has no reach at reach."),
            (changed { $0["reach"] = "tint" }, "Expected one number, not 4 numbers at reach."),
            (control(0, "type", "slider"), "Unknown control type \"slider\" at controls[0].type."),
            (control(0, "default", 500), "The default 500.0 is outside the range at controls[0].default."),
            (control(1, "id", "radius"), "Another control is called \"radius\" at controls[1].id."),
            (control(1, "id", "seconds"), "\"seconds\" is a name expressions already use at controls[1].id."),
            (control(4, "default", [1, 1, 1]), "Expected a list of 2 numbers, one per component at controls[4].default."),
            (control(5, "default", "medium"), "The default \"medium\" isn't one of the options at controls[5].default."),
            (filter("filter", "CINope"), "Core Image has no filter \"CINope\" at after[0].filter."),
            (filter("parameters", ["inputNope": "1"]), "CIBloom has no input \"inputNope\" at after[0].parameters.inputNope."),
            (filter("when", "mode"), "\"mode\" is a choice; read it as index(mode) at after[0].when."),
            (changed { $0["pictures"] = [["id": "map", "from": "input"], ["id": "other", "from": "input"]] },
             "It already reads a picture from input at pictures[1].from."),
            (changed { $0["pictures"] = [["id": "flow", "from": "motion"]] },
             "The motion, and only the motion, says how many frames ahead it is at pictures[0]."),
            (changed { $0["pictures"] = [["id": "map", "from": "input", "ahead": "2"]] },
             "The motion, and only the motion, says how many frames ahead it is at pictures[0]."),
            (changed { $0["pictures"] = [["id": "radius", "from": "input"]] },
             "\"radius\" isn't a name a picture can take: use letters and digits, not a control's at pictures[0].id."),
            (changed { $0["pictures"] = [["id": "map", "from": "input"]]; $0["drawsWhen"] = "radius > 0" },
             "Unknown name \"radius\"; drawsWhen reads only whether it has its pictures at drawsWhen."),
            (changed {
                $0["kernel"] = ["file": "kernel.metal", "function": "exGlow", "type": "color"]
                $0["input"] = nil; $0["reach"] = nil; $0["pictures"] = [["id": "map", "from": "input"]]
            }, "Only a general kernel reads more than one picture at pictures[0]."),
        ]
        for (manifest, message) in cases {
            #expect(try problem(manifest) == "The package can't be used. " + message)
        }
        #expect(try problem(changed { $0["formatVersion"] = 2 }) == "The package has format version 2; this app reads version 1.")
        #expect(try problem(changed { $0["formatVersion"] = true }) == "The package has format version none; this app reads version 1.")
        // A manifest that isn't JSON gives no version.
        let unreadable = try write(glow)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("{ \"formatVersion\": 1,".utf8).write(to: unreadable.appending(path: "effect.json"))
        let error = #expect(throws: (any Error).self) { try EffectPackageStore.read(unreadable) }
        #expect(error?.localizedDescription == "The package has format version none; this app reads version 1.")
        // Packages that ship with the app keep the names their effects
        // were saved under before they were packages.
        #expect(try problem(changed { $0["id"] = "glow" }, builtIn: true) == nil)
    }

    /// A manifest's numbers are read whatever their size, and one that
    /// is whole but no Int is a problem with the package, not a crash at
    /// launch.
    @Test func numbersOfAnySizeAreReadOrReported() throws {
        var huge = glow
        huge["version"] = 1e30
        #expect(try problem(huge) == "The package can't be used. Expected a whole number at version.")

        // An integer a Double can't hold exactly, where a number goes.
        let inexact = 9_007_199_254_740_993
        var manifest = glow
        var controls = manifest["controls"] as! [[String: Any]]
        controls[0]["default"] = inexact
        controls[0]["range"] = nil
        controls[0]["step"] = inexact
        controls[3]["default"] = [inexact, 0]
        manifest["controls"] = controls
        defer { try? FileManager.default.removeItem(at: folder) }
        let package = try EffectPackageStore.read(try write(manifest))
        let read = Dictionary(uniqueKeysWithValues: package.controls.map { ($0.kind.savedName, $0) })
        #expect(read["radius"]?.defaultValues == [Double(inexact)] && read["radius"]?.dragStep == Double(inexact))
        // A point's default, which a cast used to drop for [0, 0].
        #expect(read["middle"]?.defaultValues == [Double(inexact), 0])
    }

    @Test func loadingListsThePackagesAndWhatCouldntBeRead() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(glow)
        var broken = glow
        broken["arguments"] = ["radius +"]
        try write(broken, named: "Broken.amveffect")
        try write(glow, named: "Not a package")
        let library = EffectPackageStore.load(from: folder)
        #expect(library.packages.map(\.id) == ["com.example.glow"])
        #expect(library.problems.map(\.url.lastPathComponent) == ["Broken.amveffect"])
        #expect(library.problems.first?.message == "The package can't be used. The expression ends too soon at arguments[0].")
        #expect(EffectPackageStore.load(from: folder.appending(path: "nowhere")).packages.isEmpty)
    }

    @Test func aPackageEffectIsSavedUnderItsOwnNames() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let package = try EffectPackageStore.read(try write(glow))
        let registry = EffectRegistry.withBuiltIns([package])
        try EffectRegistry.$override.withValue(registry) {
            var effect = Effect(kind: package.kind)
            let radius = effect.controls.firstIndex { $0.kind.savedName == "radius" }!
            effect.controls[radius].setComponent(0, to: 40, at: .zero)
            let bundle = EffectBundle(effects: [EffectBundle.Effect(effect: effect)], origin: .zero)
            let presets = folder.appending(path: "Presets", directoryHint: .isDirectory)
            let saved = try PresetStore.save(bundle, named: "Big Glow", in: presets)

            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: saved.url)) as! [String: Any]
            let entry = (json["effects"] as! [[String: Any]])[0]
            #expect(entry["kind"] as? String == "com.example.glow")
            #expect((entry["controls"] as! [[String: Any]]).map { $0["kind"] as! String } == [
                "radius", "speed", "tint", "middle", "gains", "mode", "amount",
            ])

            let read = try PresetStore.read(saved.url).bundle.effects[0].effect
            #expect(read.kind == package.kind)
            #expect(read.controls.map(\.kind) == effect.controls.map(\.kind))
            #expect(read.control(effect.controls[radius].kind)?.values(at: .zero) == [40])
        }
    }

    /// Posterize, saved when it was written in Swift (as the app writes
    /// times, in rational seconds), reads as the package and is saved as it
    /// was.
    @Test func anEffectSavedBeforeItsLookMovedReadsAndSavesTheSame() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let effects: [[String: Any]] = [[
            "id": UUID().uuidString, "kind": "posterize",
            "controls": [
                ["id": UUID().uuidString, "kind": "levels", "value": 5],
                ["id": UUID().uuidString, "kind": "amount", "keyframes": [["time": "0/1s", "value": 20], ["time": "1/1s", "value": 90]]],
            ],
        ]]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "Old.json")
        try JSONSerialization.data(withJSONObject: ["formatVersion": 1, "name": "Old", "effects": effects]).write(to: url)

        let read = try PresetStore.read(url)
        let effect = read.bundle.effects[0].effect
        #expect(effect.kind == .posterize && effect.kind.definition.package != nil)
        #expect(effect.control(EffectKind.posterize.controlKind(savedAs: "levels")!)?.values(at: .zero) == [5])

        let saved = try PresetStore.save(read.bundle, named: "Again", in: folder)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: saved.url)) as! [String: Any]
        #expect(NSArray(array: json["effects"] as! [[String: Any]]) == NSArray(array: effects))
    }
}

/// Counting a kernel's parameters as written.
@Suite struct KernelSignatureTests {
    private func count(_ source: String, warp: Bool = false) -> Int? {
        EffectPackageStore.parameterCount(of: "exGlow", in: source, warp: warp)
    }

    @Test func parametersAreCountedHoweverTheyAreWritten() {
        // Across lines.
        #expect(count("""
        extern "C" [[stitchable]] float4 exGlow(
            coreimage::sample_t s,
            float space,
            float strength
        ) { return s; }
        """) == 3)
        // Comments inside, with commas of their own.
        #expect(count("""
        extern "C" [[stitchable]] float4 exGlow(coreimage::sample_t s, /* the space, as the app's */ float space,
            float strength // how much, from 0, to 1
        ) { return s; }
        """) == 3)
        // A default value, qualifiers and an address space.
        #expect(count("""
        extern "C" [[stitchable]] float4 exGlow(coreimage::sample_t s, const float space, float strength = 1.0, constant float2& offset)
        """) == 4)
        // A template's comma, and the destination Core Image passes itself.
        #expect(count("""
        extern "C" [[stitchable]] float4 exGlow(coreimage::sampler s, float space, vec<float, 2> offset, coreimage::destination dest)
        """) == 3)
        // Another function whose name starts the same, before it.
        #expect(count("""
        extern "C" [[stitchable]] float4 exGlowHelper(coreimage::sample_t s, float space) { return s; }
        float4 exGlowing(float4 c) { return c; }
        extern "C" [[stitchable]] float4 exGlow(coreimage::sample_t s, float space, float a, float b) { return exGlowing(s); }
        """) == 4)
        // A warp's, found by its float2.
        #expect(count("extern \"C\" [[stitchable]] float2 exGlow(float a, coreimage::destination dest) { return dest.coord(); }", warp: true) == 1)
    }

    @Test func aListThatCantBeReadIsntCounted() {
        // Declared as another type than the kernel's.
        #expect(count("extern \"C\" [[stitchable]] float2 exGlow(float a, coreimage::destination dest)") == nil)
        // A preprocessor line inside.
        #expect(count("""
        extern "C" [[stitchable]] float4 exGlow(coreimage::sample_t s, float space
        #if WIDE
            , float width
        #endif
        ) { return s; }
        """) == nil)
        // Never closed.
        #expect(count("extern \"C\" [[stitchable]] float4 exGlow(coreimage::sample_t s, float space") == nil)
        // A bracket that closes what it didn't open.
        #expect(count("extern \"C\" [[stitchable]] float4 exGlow(coreimage::sample_t s, float a = b > c, float space)") == nil)
    }
}

/// What the app hands out: the packages that ship, and the one new ones
/// are made from.
@Suite struct ShippedEffectPackageTests {
    @Test func everyShippedPackageReadsAndItsParametersAreCounted() throws {
        #expect(EffectRegistry.builtInPackages.problems.isEmpty)
        for package in EffectRegistry.builtInPackages.packages {
            // The check of its arguments against its kernel ran.
            #expect(EffectPackageStore.parameterCount(of: package.kernelFunction, in: package.kernelSource, warp: package.kernelType == .warp) != nil, "\(package.id)")
        }
    }

    @Test func theTemplateIsShippedButNotRead() throws {
        let folder = try #require(EffectPackageStore.builtInFolder)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: EffectPackageStore.templateName).appending(path: "effect.json").path))
        let library = EffectPackageStore.loadBuiltIn()
        #expect(!library.packages.contains { $0.url.lastPathComponent == EffectPackageStore.templateName })
        #expect(!library.problems.contains { $0.url.lastPathComponent == EffectPackageStore.templateName })
    }

    @Test func theTemplateFilledInReadsCountsAndCompiles() throws {
        let template = try #require(EffectPackageStore.builtInFolder).appending(path: EffectPackageStore.templateName)
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-template-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Filled.amveffect", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: template, to: url)
        for name in ["effect.json", "kernel.metal"] {
            let file = url.appending(path: name)
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(text.contains("__ID__") || text.contains("__FUNCTION__"), "\(name) has its placeholders")
            try text.replacingOccurrences(of: "\"__NAME__\"", with: "\"Filled\"")
                .replacingOccurrences(of: "__ID__", with: "user.filled")
                .replacingOccurrences(of: "__FUNCTION__", with: "userFilled")
                .write(to: file, atomically: true, encoding: .utf8)
        }
        // Read, which counts its parameters against its arguments.
        let package = try EffectPackageStore.read(url)
        #expect(package.id == "user.filled" && package.name == "Filled" && package.kernelFunction == "userFilled")
        #expect(EffectPackageStore.parameterCount(of: package.kernelFunction, in: package.kernelSource, warp: false) != nil)
        #expect(PackageKernels.problem(for: package) == nil)
    }
}
