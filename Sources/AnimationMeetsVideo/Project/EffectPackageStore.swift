import CoreImage
import Foundation
import Observation
import Synchronization

/// An effect package that can't be used, and why.
struct EffectPackageProblem: Identifiable, Equatable, Sendable {
    var url: URL
    var message: String

    var id: URL { url }
}

/// The person's packages as the app runs: installed at launch, away from
/// the main thread; their kernels compiled in the background, and which
/// don't compile, and why, for the effects library; and the Effects folder
/// watched, so a package changed there is read again. The packages that
/// couldn't be read or installed are the registry's `problems`.
@MainActor
@Observable
final class EffectPackageStatus {
    static let shared = EffectPackageStatus()

    /// Why each package's kernel doesn't compile, by package ID.
    private(set) var kernelProblems: [String: String]
    /// Bumped as packages are installed, changed or approved while the app
    /// runs, so what lists the effects (read from the registry, which
    /// isn't observed) and what draws them do again.
    private(set) var revision = 0
    /// Whether this launch left the person's packages out (the recovery
    /// launch, `RecoveryLaunch`): none is installed, compiled or watched.
    private(set) var externalEffectsOff = false

    /// Reading and installing the person's packages at launch, which what
    /// reads a project or installs a package waits for.
    @ObservationIgnored private var launch: Task<Void, Never>?
    /// The content hash each package's kernel was last sent to compile at,
    /// by ID, so a compile that finishes after a newer one's doesn't put
    /// back what it found.
    @ObservationIgnored private var compiling: [String: String] = [:]
    /// The reloads asked for, one after another, so an older read of a
    /// package never lands after a newer one.
    @ObservationIgnored private var reloading: Task<Void, Never>?
    @ObservationIgnored private var watcher: EffectFolderWatcher?
    /// The reload waiting for each package's changes to settle, put off
    /// again by each change, so an editor's save of a file and its rename
    /// into place reads the package once.
    @ObservationIgnored private var settling: [URL: Task<Void, Never>] = [:]
    /// Each package's files and when they changed, as last read, so a
    /// change event that changed none of them reads nothing again.
    @ObservationIgnored private var stamps: [URL: [String: Date]] = [:]
    /// Puts a package read again into the registry (`EffectRegistry.reload`);
    /// a test's own registry instead.
    @ObservationIgnored private let reloadIntoRegistry: @Sendable (URL, Result<EffectPackage, any Error>?) -> EffectRegistry.Reload

    init(
        kernelProblems: [String: String] = [:],
        reloadingInto reload: @escaping @Sendable (URL, Result<EffectPackage, any Error>?) -> EffectRegistry.Reload = EffectRegistry.reload
    ) {
        self.kernelProblems = kernelProblems
        reloadIntoRegistry = reload
    }

    /// Reads the person's packages in `folder` and installs them in the
    /// background (`EffectPackageStore.installAtLaunch`), then watches the
    /// folder. Called once at launch; `packagesInstalled` waits for it.
    func installAtLaunch(from folder: URL = EffectPackageStore.defaultFolder) {
        launch = Task {
            await EffectPackageStore.installAtLaunch(from: folder)
            revision += 1
            startWatching(folder)
        }
    }

    /// The recovery launch: the built-in effects only, for when a
    /// package from outside the app keeps it from working. A project
    /// using one opens with it missing, as when its package is gone.
    func launchWithoutExternalEffects() {
        externalEffectsOff = true
        launch = Task {
            await EffectPackageStore.installAtLaunch(from: nil)
            revision += 1
        }
    }

    /// Approves `package` as it is now (`EffectApproval`), then compiles
    /// its kernel, and what uses it draws again.
    func approve(_ package: EffectPackage) async {
        EffectApproval.shared.approve(package)
        revision += 1
        await compile([package], priority: .userInitiated)
        revision += 1
    }

    /// Returns once launch has installed the person's packages; at once if
    /// it has, or isn't installing any. Reading a project waits for this,
    /// so its package effects are known.
    func packagesInstalled() async {
        await launch?.value
    }

    /// Reads the package at `url`, adds it to the registry beside those
    /// installed, and compiles its kernel. Throws why it can't be used.
    func install(_ url: URL) async throws -> EffectPackage {
        await packagesInstalled()
        guard !externalEffectsOff else {
            throw EffectPackageError("Effects from outside the app are off for this launch. Quit and open the app again, without holding Shift, to install it.")
        }
        let package = try EffectPackageStore.read(url)
        // Already installed when the folder's watcher read it first.
        if let installed = EffectRegistry.current.effect(named: package.id)?.package,
           installed.url.standardizedFileURL == url.standardizedFileURL, installed.contentHash == package.contentHash {
            return installed
        }
        try EffectRegistry.add(package)
        revision += 1
        await compile([package], priority: .userInitiated)
        return package
    }

    /// Compiles each package's kernel away from the main thread, then
    /// says which failed.
    func compileKernels(of packages: [EffectPackage]) async {
        await compile(packages, priority: .utility)
    }

    /// Compiles `packages`' kernels a few at a time, then sets or clears
    /// each one's problem, unless a newer version of it was sent to compile
    /// meanwhile; problems of packages not among them are kept.
    private func compile(_ packages: [EffectPackage], priority: TaskPriority) async {
        for package in packages { compiling[package.id] = package.contentHash }
        let problems = await Task.detached(priority: priority) { await Self.problems(compiling: packages) }.value
        for package in packages where compiling[package.id] == package.contentHash {
            kernelProblems[package.id] = problems[package.id]
        }
    }

    /// Why each of `packages`' kernels doesn't compile, by ID. Compiled
    /// as many at once as there are cores less one, left for the rest of
    /// the app; `PackageKernels` keeps its outcomes behind a lock, and
    /// compiles each from its own source.
    nonisolated private static func problems(compiling packages: [EffectPackage]) async -> [String: String] {
        let width = max(1, ProcessInfo.processInfo.activeProcessorCount - 1)
        return await withTaskGroup(of: (String, String?).self) { group in
            var waiting = packages.makeIterator()
            func start() -> Bool {
                guard let package = waiting.next() else { return false }
                group.addTask { (package.id, PackageKernels.problem(for: package)) }
                return true
            }
            for _ in 0..<width where !start() { break }
            var problems: [String: String] = [:]
            for await (id, problem) in group {
                if let problem { problems[id] = problem }
                _ = start()
            }
            return problems
        }
    }

    // MARK: Reloading

    /// Watches `folder` for packages changed, added or removed in it, and
    /// reads each again (`reload`). Does nothing if it is watching already.
    func startWatching(_ folder: URL = EffectPackageStore.defaultFolder) {
        guard watcher == nil else { return }
        watcher = EffectFolderWatcher(folder: folder, latency: 0.1) { [weak self] urls in self?.settle(urls) }
    }

    /// Reloads each of `urls` once it has gone 0.3 s without changing.
    private func settle(_ urls: [URL]) {
        for url in urls {
            settling[url]?.cancel()
            settling[url] = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let self else { return }
                settling[url] = nil
                queueReload([url])
            }
        }
    }

    /// Reads the package at `url` again, for one changed, added or removed
    /// while the app runs, and installs what changed (see
    /// `EffectRegistry.reloading`), after any reload asked for before.
    func reload(_ url: URL) async {
        await queueReload([url]).value
    }

    @discardableResult
    private func queueReload(_ urls: [URL]) -> Task<Void, Never> {
        let previous = reloading
        let task = Task {
            await previous?.value
            for url in urls { await reloadNow(url) }
        }
        reloading = task
        return task
    }

    /// Reads the package at `url` again, if it is still there, and puts
    /// what it finds in the registry (`EffectRegistry.reloading`): the
    /// effects of one changed in open projects are fitted to it, and the
    /// kernel of one added or changed compiled.
    private func reloadNow(_ url: URL) async {
        await packagesInstalled()
        let url = url.standardizedFileURL
        // An event that changed none of its files, such as a second for one
        // save, reads nothing again. The app's own writes (making, copying
        // or installing one) read it once, and find it installed as it is.
        let stamp = Self.stamp(of: url)
        guard stamp == nil || stamp != stamps[url] else { return }
        stamps[url] = stamp
        var read: Result<EffectPackage, any Error>?
        if stamp != nil {
            read = await Task.detached(priority: .userInitiated) { Result { try EffectPackageStore.read(url) } }.value
        }
        if case .failure(let error)? = read {
            NSLog("%@", "The effect package \(url.lastPathComponent) can't be used: \(error.localizedDescription)")
        }
        let reload = reloadIntoRegistry(url, read)
        if let changed = reload.changed, let replaced = reload.replaced {
            for session in ProjectWindows.shared.sessions { session.fitPackageEffects(newSince: [changed.id: replaced]) }
        }
        revision += 1
        if let changed = reload.changed { await compile([changed], priority: .userInitiated) }
    }

    /// When each file directly in the package at `url` last changed, by
    /// name; nil when there is no package there.
    nonisolated private static func stamp(of url: URL) -> [String: Date]? {
        guard let files = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return nil }
        return Dictionary(uniqueKeysWithValues: files.map { file in
            (file.lastPathComponent, (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        })
    }
}

struct EffectPackageLibrary: Sendable {
    var packages: [EffectPackage] = []
    var problems: [EffectPackageProblem] = []
}

/// Reads effect packages (see docs/effect-packages.md) from the person's
/// Effects folder, as strictly as a project, and installs them in the
/// `EffectRegistry` at launch.
enum EffectPackageStore {
    /// `~/Library/Application Support/AnimationMeetsVideo/Effects/`, beside
    /// the Presets folder.
    static var defaultFolder: URL {
        URL.applicationSupportDirectory
            .appending(path: "AnimationMeetsVideo", directoryHint: .isDirectory)
            .appending(path: "Effects", directoryHint: .isDirectory)
    }

    static let manifestName = "effect.json"

    /// The package type `Packaging/Info.plist` declares for `.amveffect`,
    /// so Finder shows one as a single item and opens it in the app.
    static let packageTypeIdentifier = "com.jhgfd.animationmeetsvideo.effect"

    /// The packages that ship with the app, in its resource bundle. In the
    /// app that is in Contents/Resources (scripts/build-app.sh puts it
    /// there); built by SwiftPM, beside the executable.
    static var builtInFolder: URL? {
        let name = "AnimationMeetsVideo_AnimationMeetsVideo.bundle"
        if let resources = Bundle.main.resourceURL, let bundle = Bundle(url: resources.appending(path: name)) {
            return bundle.url(forResource: "Effects", withExtension: nil)
        }
        return Bundle.module.url(forResource: "Effects", withExtension: nil)
    }

    /// The packages that ship with the app. One that can't be read is a
    /// mistake in the app, logged and left out.
    static func loadBuiltIn() -> EffectPackageLibrary {
        guard let folder = builtInFolder else {
            NSLog("The app's effect packages are missing.")
            return EffectPackageLibrary()
        }
        let library = load(from: folder, builtIn: true)
        for problem in library.problems {
            NSLog("%@", "The built-in effect package \(problem.url.lastPathComponent) can't be used: \(problem.message)")
        }
        return library
    }

    /// Reads the person's packages away from the main thread and installs
    /// them beside the built-in effects, then starts compiling every
    /// package's kernel that may be (those from outside the app only once
    /// approved, `PackageKernels`). Called once at launch, by
    /// `EffectPackageStatus.installAtLaunch`, which a project waits for
    /// before it is read; with no folder, the built-in effects alone.
    @MainActor
    static func installAtLaunch(from folder: URL? = defaultFolder) async {
        let library = await Task.detached(priority: .userInitiated) {
            // The built-in packages, read the first time the registry is
            // used, are read here rather than on the main thread.
            _ = EffectRegistry.builtIn
            return folder.map { load(from: $0) } ?? EffectPackageLibrary()
        }.value
        for problem in library.problems {
            NSLog("%@", "The effect package \(problem.url.lastPathComponent) can't be used: \(problem.message)")
        }
        EffectRegistry.install(library.packages, problems: library.problems)
        // Compiled now rather than at first use, so a kernel's mistake shows
        // up at once and the first frame of a look doesn't wait on it.
        let packages = EffectRegistry.current.effects.compactMap(\.package)
        Task { await EffectPackageStatus.shared.compileKernels(of: packages) }
    }

    /// Every package in the folder, and each that couldn't be read.
    /// `builtIn` packages, which ship with the app, may take IDs without a
    /// dot.
    static func load(from folder: URL, builtIn: Bool = false) -> EffectPackageLibrary {
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else {
            return EffectPackageLibrary()
        }
        var library = EffectPackageLibrary()
        for url in urls.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending })
        where url.pathExtension == EffectPackage.fileExtension {
            do {
                library.packages.append(try read(url, builtIn: builtIn))
            } catch {
                library.problems.append(EffectPackageProblem(url: url, message: error.localizedDescription))
            }
        }
        return library
    }

    /// Reads one package folder.
    static func read(_ url: URL, builtIn: Bool = false) throws -> EffectPackage {
        let manifest = url.appending(path: manifestName)
        guard let data = try? Data(contentsOf: manifest) else {
            throw EffectPackageError("The package has no \(manifestName).")
        }
        // Parsed once, for its version, its shape and the package. One that
        // isn't a JSON object gives no version.
        let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let problem = JSONFile.versionMismatch(in: parsed, expecting: EffectPackage.formatVersion, noun: "package") {
            throw EffectPackageError(problem)
        }
        guard let object = parsed else { throw EffectPackageError("The package's \(manifestName) isn't a JSON object.") }
        do {
            try StrictJSON.validate(object, against: shape)
            return try Reader(url: url, builtIn: builtIn, manifest: data).package(from: object)
        } catch let problem as JSONShapeError {
            throw EffectPackageError("The package can't be used. \(problem.sentence)")
        }
    }

    // MARK: Making one

    /// The ID a package made from the app takes: `user.` and its name in
    /// camel case, of its letters and digits ("My Glow" is `user.myGlow`),
    /// those of other scripts written in Latin letters first ("Ölfarbe" is
    /// `user.olfarbe`, "光" is `user.guang`), as IDs and Metal names must
    /// be. A name with no letter to start it ("2 Fast", "★") takes
    /// `user.effect`, or `user.effect2` and on, the first neither installed
    /// nor taken by a package in `folder`.
    static func userID(for name: String, in folder: URL = defaultFolder) -> String {
        identity(for: name, in: folder).id
    }

    /// The ID a package called `name` takes (`userID`), and its kernel's
    /// function: the ID's name with `user` in front, so it can't be a
    /// Metal word such as `half`.
    private static func identity(for name: String, in folder: URL) -> (id: String, function: String) {
        if let camel = camelCase(name) {
            return ("user.\(camel)", "user" + camel.prefix(1).uppercased() + camel.dropFirst())
        }
        let inFolder = packageIDs(in: folder)
        for number in 1... {
            let suffix = number == 1 ? "" : String(number)
            let id = "user.effect\(suffix)"
            if EffectRegistry.current.effect(named: id) == nil, !inFolder.contains(id) { return (id, "userEffect\(suffix)") }
        }
        preconditionFailure("Every ID is taken")
    }

    private static func camelCase(_ name: String) -> String? {
        let latin = name.applyingTransform(StringTransform("Any-Latin; Latin-ASCII"), reverse: false) ?? name
        let words = latin.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        guard let first = words.first, first.first?.isLetter == true else { return nil }
        return first.prefix(1).lowercased() + first.dropFirst() + words.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }

    /// The IDs the packages in `folder` give, read or not, as far as their
    /// effect.json says one.
    private static func packageIDs(in folder: URL) -> Set<String> {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return Set(urls.filter { $0.pathExtension == EffectPackage.fileExtension }.compactMap { url in
            let data = try? Data(contentsOf: url.appending(path: manifestName))
            return (data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["id"] as? String
        })
    }

    /// The folder name of the package new ones are made from, among those
    /// that ship (hidden, so it isn't read as one of them): a Tint, as in
    /// the guide (docs/effect-packages.md, "Writing one by hand"), with
    /// `__ID__`, `__NAME__` and `__FUNCTION__` where a new one's go.
    static let templateName = ".template.\(EffectPackage.fileExtension)"

    /// Writes a new package called `name` into `folder`, from the template
    /// (`templateName`), to change into something else. Returns its folder.
    static func makePackage(named name: String, in folder: URL = defaultFolder) throws -> URL {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw EffectPackageError("Give it a name.") }
        let (id, function) = identity(for: name, in: folder)
        guard EffectRegistry.current.effect(named: id) == nil else {
            throw EffectPackageError("An effect called \"\(id)\" is already installed.")
        }
        // The folder's name made safe; the name shown stays as typed.
        let url = folder.appending(path: "\(SafeFileName.make(name, fallback: "Effect")).\(EffectPackage.fileExtension)", directoryHint: .isDirectory)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw EffectPackageError("The Effects folder already has a package called \"\(name)\".")
        }
        guard let template = builtInFolder?.appending(path: templateName, directoryHint: .isDirectory),
              FileManager.default.fileExists(atPath: template.path)
        else {
            throw EffectPackageError("The app's starting package is missing.")
        }
        let quotedName = String(data: try JSONEncoder().encode(name), encoding: .utf8)!
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: template, to: url)
        for file in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        where ["json", "metal"].contains(file.pathExtension) {
            let text = try String(contentsOf: file, encoding: .utf8)
                .replacingOccurrences(of: "\"__NAME__\"", with: quotedName)
                .replacingOccurrences(of: "__ID__", with: id)
                .replacingOccurrences(of: "__FUNCTION__", with: function)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        return url
    }

    /// Copies `package` into `folder` as a new one to change: "Twirl Copy"
    /// (or "Twirl Copy 2", and so on, for a name already taken), its ID from
    /// that name as a made one's, version 1, its controls and kernel as they
    /// were. Returns its folder.
    static func copyPackage(_ package: EffectPackage, in folder: URL = defaultFolder) throws -> URL {
        // A package's name comes from its manifest, which anyone can write:
        // its folder's name is made safe, or "../../Desktop/x" copied it
        // outside the Effects folder.
        let folderName = { (name: String) in "\(SafeFileName.make(name, fallback: "Effect")).\(EffectPackage.fileExtension)" }
        let taken = { (name: String) in
            FileManager.default.fileExists(atPath: folder.appending(path: folderName(name)).path)
                || EffectRegistry.current.effect(named: userID(for: name, in: folder)) != nil
        }
        var name = "\(package.name) Copy"
        var number = 2
        while taken(name) {
            name = "\(package.name) Copy \(number)"
            number += 1
        }
        let id = userID(for: name, in: folder)
        let url = folder.appending(path: folderName(name), directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: package.url, to: url)
        let manifest = url.appending(path: manifestName)
        let text = try String(contentsOf: manifest, encoding: .utf8)
        let renamed = text.renamed(id: (package.id, id), name: (package.name, name))
        try renamed.text.write(to: manifest, atomically: true, encoding: .utf8)
        if renamed.certain { return url }
        // Read back when the text edit missed a key or may have changed a
        // control's instead, so a manifest it got wrong is written whole.
        if let copy = try? read(url), copy.id == id, copy.name == name, copy.version == 1 { return url }
        var json = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] ?? [:]
        json["id"] = id
        json["name"] = name
        json["version"] = 1
        try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: manifest)
        return url
    }

    // MARK: Opening one

    /// What opening the package at `url` from Finder does.
    enum Opening: Equatable {
        /// Copied into the Effects folder at `destination` and installed.
        case install(destination: URL)
        /// It is the one installed, in the Effects folder.
        case alreadyInstalled
        /// Another package has its folder name or ID: these folders, which
        /// replacing it removes.
        case replace(existing: [URL])
    }

    /// Reads the package at `url` and says what opening it does, against
    /// the registry in use and the packages in `folder`. Throws why it
    /// can't be used; one can't replace a look of the app's, whose IDs have
    /// no dot, as every other package's must.
    static func opening(_ url: URL, into folder: URL = defaultFolder) throws -> (EffectPackage, Opening) {
        let package = try read(url)
        let destination = folder.appending(path: url.lastPathComponent, directoryHint: .isDirectory)
        let installed = EffectRegistry.current.effect(named: package.id)?.package
        if url.standardizedFileURL == destination.standardizedFileURL {
            return (package, installed?.url.standardizedFileURL == destination.standardizedFileURL ? .alreadyInstalled : .install(destination: destination))
        }
        var existing: [URL] = []
        if FileManager.default.fileExists(atPath: destination.path) { existing.append(destination) }
        if let installed, !existing.contains(where: { $0.standardizedFileURL == installed.url.standardizedFileURL }) {
            existing.append(installed.url)
        }
        return (package, existing.isEmpty ? .install(destination: destination) : .replace(existing: existing))
    }

    /// Copies the package at `url` into `folder`, replacing `replacing`.
    /// Returns where it is. The new package is copied in whole beside its
    /// place before anything it replaces goes: removing them first lost a
    /// package the person wrote when the copy then failed.
    @discardableResult
    static func copyIn(_ url: URL, into folder: URL = defaultFolder, replacing: [URL] = []) throws -> URL {
        let fileManager = FileManager.default
        let destination = folder.appending(path: url.lastPathComponent, directoryHint: .isDirectory)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let isDestination = { (other: URL) in other.standardizedFileURL == destination.standardizedFileURL }
        if !isDestination(url) {
            // A hidden name no listing takes for a package.
            let partial = folder.appending(path: ".\(UUID().uuidString).partial", directoryHint: .isDirectory)
            try fileManager.copyItem(at: url, to: partial)
            do {
                if fileManager.fileExists(atPath: destination.path) {
                    _ = try fileManager.replaceItemAt(destination, withItemAt: partial)
                } else {
                    try fileManager.moveItem(at: partial, to: destination)
                }
            } catch {
                try? fileManager.removeItem(at: partial)
                throw error
            }
        }
        // The destination itself was replaced above; other installed copies
        // of the package, elsewhere, go once the new one is in place.
        for old in replacing where !isDestination(old) {
            try fileManager.removeItem(at: old)
        }
        return destination
    }

    // MARK: Shape

    /// The units a control may have, as written in a package and as shown.
    static let units: [String: String] = ["%": "%", "°": "°", "px": " px", "s": " s", "×": "×", "/s": " /s", "turns/s": " turns/s", "frames": " frames"]

    static let categories: [EffectCategory] = [.correction, .blur, .keying, .light, .shadow, .stylize, .recolor, .noise, .distortion]

    /// What effect.json may contain.
    static let shape: JSONShape = {
        typealias O = JSONObjectShape
        func object(_ fields: [O.Field]) -> JSONObjectShape { JSONObjectShape(fields: fields) }
        let unit = JSONShape.choice(units.keys.sorted(), noun: "unit")
        let common: [O.Field] = [.required("id", .string), .required("name", .string), .required("type", .string)]
        let controls: [String: JSONObjectShape] = [
            "number": object(common + [
                .required("default", .number), .optional("range", .numbers(count: 2)), .optional("unit", unit),
                .optional("step", .number), .optional("whole", .bool), .optional("rate", .bool),
            ]),
            "vector": object(common + [
                .required("components", .array(.string)), .required("default", .numbers(count: nil)),
                .optional("range", .numbers(count: 2)), .optional("unit", unit), .optional("step", .number),
            ]),
            "point": object(common + [.optional("default", .numbers(count: 2)), .optional("handle", .bool)]),
            "color": object(common + [.required("default", .numbers(count: nil))]),
            "curve": object(common + [
                .optional("default", .array(.numbers(count: 2))),
                .optional("tint", .choice(CurveTint.allCases.map(\.rawValue), noun: "tint")),
            ]),
            "choice": object(common + [
                .required("options", .array(.object(object([.required("id", .string), .required("name", .string)])))),
                .required("default", .string),
            ]),
            // Where the standard Amount goes, when not last.
            "amount": object([.required("type", .string)]),
        ]
        return .object(object([
            .required("formatVersion", .integer), .required("id", .string), .required("version", .integer),
            .required("name", .string),
            .required("category", .choice(categories.map(\.rawValue), noun: "category")),
            .required("symbol", .string),
            .required("kernel", .object(object([
                .required("file", .string), .required("function", .string),
                .required("type", .choice(EffectPackage.KernelType.allCases.map(\.rawValue), noun: "kernel type")),
            ]))),
            .required("controls", .array(.tagged(key: "type", noun: "control type", controls))),
            .optional("amount", .bool),
            .required("arguments", .array(.string)),
            .optional("generates", .bool), .optional("changesEveryFrame", .bool),
            .optional("dependsOnPixelSize", .bool), .optional("flashes", .any), .optional("linear", .bool),
            .optional("perPixel", .bool),
            .optional("reach", .string),
            .optional("input", .choice(EffectPackage.Edges.allCases.map(\.rawValue), noun: "input")),
            .optional("pictures", .array(.object(object([
                .required("id", .string),
                .required("from", .choice(EffectPackage.Picture.Source.allCases.map(\.rawValue), noun: "picture source")),
                .optional("delay", .string), .optional("missing", .choice(["transparent", "picture"], noun: "missing picture")),
                .optional("ahead", .string), .optional("control", .string),
            ])))),
            .optional("graph", .object(object([
                .optional("curves", .array(.string)),
                .optional("handles", .array(.object(object([
                    .required("name", .string), .required("x", .string), .required("y", .string), .required("set", .any),
                ])))),
                .optional("levels", .array(.object(object([
                    .required("name", .string), .optional("tint", .choice(CurveTint.allCases.map(\.rawValue), noun: "tint")),
                    .required("inputBlack", .string), .required("gamma", .string), .required("inputWhite", .string),
                    .required("outputBlack", .string), .required("outputWhite", .string),
                ])))),
            ]))),
            .optional("viewer", .object(object([
                .optional("anchor", .object(object([
                    .required("shape", .choice(EffectPackage.Viewer.Anchor.Shape.allCases.map(\.rawValue), noun: "shape")),
                    .required("position", .string), .required("anchor", .string), .required("size", .string), .optional("angle", .string),
                ]))),
                .optional("handles", .array(.object(object([
                    .required("name", .string), .required("x", .string), .required("y", .string), .required("set", .any),
                ])))),
                .optional("guides", .array(.any)),
            ]))),
            .optional("drawsWhen", .string),
            .optional("repeat", .object(object([
                .required("count", .string), .optional("index", .string),
                .optional("countWhilePlaying", .string), .optional("indexWhilePlaying", .string),
                .optional("start", .choice(["picture", "clear"], noun: "start")),
            ]))),
            .optional("after", .array(.object(object([
                .required("filter", .string), .optional("when", .string), .optional("parameters", .any),
                .optional("input", .choice(EffectPackage.Edges.allCases.map(\.rawValue), noun: "input")),
            ])))),
        ]))
    }()

    // MARK: Reading

    /// How many parameters the kernel's function declares, less a
    /// `destination`, which Core Image passes itself: across lines, with
    /// comments, qualifiers and default values. Nil when its declaration
    /// (`[[stitchable]]`, the type a `warp` kernel or another returns, the
    /// name) isn't found, which compiling it then reports, or when its list
    /// can't be read with certainty (brackets that don't balance, or a
    /// preprocessor line inside), which is logged once rather than risk
    /// reporting a mismatch that isn't there. Only counted, not checked for
    /// type.
    static func parameterCount(of function: String, in source: String, warp: Bool) -> Int? {
        let code = source.replacing(/\/\/[^\n]*|\/\*[\s\S]*?\*\//, with: " ")
        let declaration = "\\[\\[\\s*stitchable\\s*\\]\\]\\s*" + (warp ? "float2" : "float4") + "\\s+"
            + NSRegularExpression.escapedPattern(for: function) + "\\s*\\("
        guard let start = code.range(of: declaration, options: .regularExpression) else { return nil }
        var parameters: [String] = []
        var current = ""
        var depth = 0
        var closed = false
        for character in code[start.upperBound...] {
            if depth == 0, character == ")" || character == "," {
                parameters.append(current)
                current = ""
                if character == ")" {
                    closed = true
                    break
                }
                continue
            }
            if "(<[".contains(character) { depth += 1 }
            if ")>]".contains(character) { depth -= 1 }
            if depth < 0 { break }
            current.append(character)
        }
        guard closed, !parameters.contains(where: { $0.contains("#") }) else {
            let first = uncounted.withLock { $0.insert(function).inserted }
            if first { NSLog("%@", "The parameters of kernel \(function) couldn't be counted with certainty, so its arguments aren't checked against them.") }
            return nil
        }
        return parameters.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.contains("destination") }.count
    }

    /// The kernels whose parameters couldn't be counted, logged once each.
    private static let uncounted = Mutex<Set<String>>([])

    /// Turns a checked effect.json into a package, throwing the first
    /// problem the shape can't catch, with where it is.
    private struct Reader {
        let url: URL
        let builtIn: Bool
        let manifest: Data

        func package(from json: [String: Any]) throws -> EffectPackage {
            let id = json["id"] as! String
            guard EffectPackage.isValidID(id) else {
                throw JSONShapeError(
                    message: "\"\(id)\" isn't a valid ID: use letters, digits and hyphens, in parts joined by dots", path: "id"
                )
            }
            guard builtIn || id.contains(".") else {
                throw JSONShapeError(message: "The ID \"\(id)\" needs a dot, as in \"com.example.\(id)\"", path: "id")
            }
            // Numbers are read through StrictJSON, never cast: a cast fails
            // on a number that isn't exactly the type, which the shape lets
            // through as a number, and `as!` would crash the app at launch.
            guard let version = StrictJSON.integer(json["version"]) else {
                throw JSONShapeError(message: "Expected a whole number", path: "version")
            }
            guard version >= 1 else { throw JSONShapeError(message: "The version starts at 1", path: "version") }

            let kernel = json["kernel"] as! [String: Any]
            let kernelType = EffectPackage.KernelType(rawValue: kernel["type"] as! String)!
            let function = kernel["function"] as! String
            let source = try kernelSource(file: kernel["file"] as! String, function: function)

            var controls: [ControlDefinition] = []
            var names: [String: EffectExpression.ValueType] = [:]
            var rates: Set<ControlKind> = []
            var amountIndex: Int?
            for (index, entry) in (json["controls"] as! [[String: Any]]).enumerated() {
                let path = "controls[\(index)]"
                if entry["type"] as? String == "amount" {
                    guard amountIndex == nil else { throw JSONShapeError(message: "Amount is placed twice", path: path) }
                    amountIndex = controls.count
                    continue
                }
                let control = try self.control(entry, package: id, path: path)
                let controlID = control.kind.savedName
                guard names[controlID] == nil else { throw JSONShapeError(message: "Another control is called \"\(controlID)\"", path: path + ".id") }
                names[controlID] = valueType(entry["type"] as! String, control)
                if entry["rate"] as? Bool == true { rates.insert(control.kind) }
                controls.append(control)
            }

            func expression(_ text: String, _ path: String) throws -> EffectExpression {
                do {
                    return try EffectExpression(text, names: names)
                } catch {
                    throw JSONShapeError(message: error.message, path: path)
                }
            }
            func number(_ text: String, _ path: String) throws -> EffectExpression {
                let parsed = try expression(text, path)
                guard parsed.type == .number else { throw JSONShapeError(message: "Expected one number, not \(parsed.type.noun)", path: path) }
                return parsed
            }

            var pictures: [EffectPackage.Picture] = []
            for (index, entry) in (json["pictures"] as? [[String: Any]] ?? []).enumerated() {
                let path = "pictures[\(index)]"
                guard kernelType == .general else {
                    throw JSONShapeError(message: "Only a general kernel reads more than one picture", path: path)
                }
                let pictureID = entry["id"] as! String
                guard EffectPackage.isValidControlID(pictureID), names[pictureID] == nil, !pictures.contains(where: { $0.id == pictureID }) else {
                    throw JSONShapeError(message: "\"\(pictureID)\" isn't a name a picture can take: use letters and digits, not a control's", path: path + ".id")
                }
                let source = EffectPackage.Picture.Source(rawValue: entry["from"] as! String)!
                guard (entry["ahead"] != nil) == (source == .motion) else {
                    throw JSONShapeError(message: "The motion, and only the motion, says how many frames ahead it is", path: path)
                }
                guard source == .moment || source == .curve || !pictures.contains(where: { $0.source == source }) else {
                    throw JSONShapeError(message: "It already reads a picture from \(source.rawValue)", path: path + ".from")
                }
                guard (entry["delay"] != nil) == (source == .moment), entry["missing"] == nil || source == .moment else {
                    throw JSONShapeError(message: "A moment, and only a moment, has a delay and says what a missing one is", path: path)
                }
                var control: ControlKind?
                if let name = entry["control"] as? String {
                    guard source == .curve else {
                        throw JSONShapeError(message: "Only a curve is made from a control", path: path + ".control")
                    }
                    guard names[name] == .curve else {
                        throw JSONShapeError(message: "\"\(name)\" isn't one of its curve controls", path: path + ".control")
                    }
                    control = ControlKind(package: id, control: name)
                } else if source == .curve {
                    throw JSONShapeError(message: "A curve names the curve control it is made from", path: path)
                }
                pictures.append(EffectPackage.Picture(
                    id: pictureID, source: source, missingIsPicture: entry["missing"] as? String == "picture", control: control
                ))
            }
            var flags: [String: EffectExpression.ValueType] = [:]
            if pictures.contains(where: { $0.source == .input }) { flags["hasInput"] = .number }
            if pictures.contains(where: { $0.source == .against }) { flags["hasAgainst"] = .number }
            if pictures.contains(where: { $0.source == .motion }) { flags["hasMotion"] = .number }
            names.merge(flags) { own, _ in own }
            // A repeated kernel's passes, and the copy or band each draws.
            var repeats: EffectPackage.Repeat?
            if let entry = json["repeat"] as? [String: Any] {
                guard kernelType == .general else {
                    throw JSONShapeError(message: "Only a general kernel draws over what it drew before", path: "repeat")
                }
                names["pass"] = .number
                names["passes"] = .number
                names["index"] = .number
                let counts = try ["count", "countWhilePlaying"].map { key in try (entry[key] as? String).map { try number($0, "repeat.\(key)") } }
                let indices = try ["index", "indexWhilePlaying"].map { key in try (entry[key] as? String).map { try number($0, "repeat.\(key)") } }
                repeats = EffectPackage.Repeat(
                    count: counts[0]!, index: indices[0], countWhilePlaying: counts[1], indexWhilePlaying: indices[1],
                    startsClear: entry["start"] as? String == "clear"
                )
            }
            for (index, entry) in (json["pictures"] as? [[String: Any]] ?? []).enumerated() {
                if let text = entry["delay"] as? String { pictures[index].delay = try number(text, "pictures[\(index)].delay") }
                if let text = entry["ahead"] as? String { pictures[index].ahead = try number(text, "pictures[\(index)].ahead") }
            }
            var drawsWhen: EffectExpression?
            if let text = json["drawsWhen"] as? String {
                do {
                    drawsWhen = try EffectExpression(text, names: flags)
                } catch {
                    throw JSONShapeError(message: error.message + "; drawsWhen reads only whether it has its pictures", path: "drawsWhen")
                }
            }

            let arguments = try (json["arguments"] as! [String]).enumerated().map { try expression($1, "arguments[\($0)]") }
            var reach: EffectExpression?
            if let text = json["reach"] as? String {
                guard kernelType != .color else {
                    throw JSONShapeError(message: "A color kernel reads only its own pixel, so it has no reach", path: "reach")
                }
                reach = try number(text, "reach")
            }
            if json["input"] != nil, kernelType != .general {
                throw JSONShapeError(message: "Only a general kernel reads past its picture's edges", path: "input")
            }
            let perPixel = json["perPixel"] as? Bool ?? false
            if perPixel {
                guard kernelType == .general else {
                    throw JSONShapeError(message: "Only a general kernel says it reads only its own pixel; a color kernel always does", path: "perPixel")
                }
                guard reach == nil, json["input"] == nil else {
                    throw JSONShapeError(message: "A kernel that reads only its own pixel reads nothing beside it, so it has no reach or input", path: "perPixel")
                }
            }
            let flashes: EffectPackage.Flashing
            switch json["flashes"] {
            case nil: flashes = .never
            case let condition as String: flashes = .when(try number(condition, "flashes"))
            case let always as NSNumber where CFGetTypeID(always) == CFBooleanGetTypeID(): flashes = always.boolValue ? .always : .never
            default: throw JSONShapeError(message: "Expected true, false or a condition", path: "flashes")
            }
            var after: [EffectPackage.Filter] = []
            for (index, entry) in (json["after"] as? [[String: Any]] ?? []).enumerated() {
                let path = "after[\(index)]"
                let name = entry["filter"] as! String
                guard let inputKeys = Self.inputKeys(ofFilter: name) else {
                    throw JSONShapeError(message: "Core Image has no filter \"\(name)\"", path: path + ".filter")
                }
                if let given = entry["parameters"], !(given is [String: Any]) {
                    throw JSONShapeError(message: "Expected an object", path: path + ".parameters")
                }
                var parameters: [(key: String, value: EffectExpression)] = []
                for (key, value) in (entry["parameters"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
                    let place = path + ".parameters." + key
                    guard inputKeys.contains(key), key != kCIInputImageKey else {
                        throw JSONShapeError(message: "\(name) has no input \"\(key)\"", path: place)
                    }
                    guard let text = value as? String else { throw JSONShapeError(message: "Expected text", path: place) }
                    parameters.append((key, try expression(text, place)))
                }
                let when = try (entry["when"] as? String).map { try number($0, path + ".when") }
                let edges = (entry["input"] as? String).flatMap(EffectPackage.Edges.init(rawValue:)) ?? .clear
                after.append(EffectPackage.Filter(name: name, when: when, parameters: parameters, edges: edges))
            }

            let graph = try (json["graph"] as? [String: Any]).map { try self.graph($0, package: id, names: names) }
            let viewer = try (json["viewer"] as? [String: Any]).map { try self.viewer($0, package: id, names: names) }

            // Last, so a more particular problem is said first.
            let hasAmount = amountIndex != nil || json["amount"] as? Bool == true
            if let declared = EffectPackageStore.parameterCount(of: function, in: source, warp: kernelType == .warp) {
                // What the renderer passes before the arguments, and after.
                var given: [String] = []
                if kernelType != .warp { given += ["its picture", "the color space"] }
                if !pictures.isEmpty { given.append(pictures.count == 1 ? "1 other picture" : "\(pictures.count) other pictures") }
                given.append(arguments.count == 1 ? "1 argument" : "\(arguments.count) arguments")
                if hasAmount { given.append("Amount") }
                let count = (kernelType == .warp ? 0 : 2) + pictures.count + arguments.count + (hasAmount ? 1 : 0)
                guard declared == count else {
                    let list = given.count > 1 ? given.dropLast().joined(separator: ", ") + " and " + given.last! : given[0]
                    throw JSONShapeError(
                        message: "\(function) takes \(declared) parameters, but is given \(count): \(list)", path: "arguments"
                    )
                }
            }

            return EffectPackage(
                url: url, id: id, version: version, name: json["name"] as! String,
                category: EffectCategory(rawValue: json["category"] as! String)!, systemImage: json["symbol"] as! String,
                contentHash: EffectPackage.contentHash(manifest, source),
                isBuiltIn: builtIn, approvalHash: EffectPackage.approvalHash(manifest, source),
                kernelType: kernelType, kernelFunction: function, kernelFile: kernel["file"] as! String, kernelSource: source,
                controls: controls,
                amountIndex: amountIndex ?? (json["amount"] as? Bool == true ? controls.count : nil), arguments: arguments,
                generates: json["generates"] as? Bool ?? false, changesEveryFrame: json["changesEveryFrame"] as? Bool ?? false,
                dependsOnPixelSize: json["dependsOnPixelSize"] as? Bool ?? false, flashes: flashes,
                rateControls: rates, reach: reach, pictures: pictures, drawsWhen: drawsWhen, repeats: repeats,
                edges: (json["input"] as? String).flatMap(EffectPackage.Edges.init(rawValue:)) ?? .clear, after: after,
                linear: json["linear"] as? Bool ?? false, graph: graph, viewer: viewer, readsOnlyItsPixel: perPixel,
                isPlacedInFrame: Self.namesFrame([json["arguments"], json["after"], json["repeat"]])
            )
        }

        /// Whether an expression in `values` uses a point or the frame's
        /// size.
        private static func namesFrame(_ values: Any?) -> Bool {
            switch values {
            case let text as String: ["center(", "frameWidth", "frameHeight", "frameCenter"].contains(where: text.contains)
            case let list as [Any?]: list.contains(where: namesFrame)
            case let entries as [String: Any]: entries.values.contains(where: namesFrame)
            default: false
            }
        }

        /// The tone graph `entry` describes: the channels it levels, or the
        /// curves it edits, and its handles, whose places are expressions of
        /// the controls and whose drags set number controls from `x` and
        /// `y`, the tones dragged to.
        private func graph(_ entry: [String: Any], package: String, names: [String: EffectExpression.ValueType]) throws -> EffectPackage.Graph {
            var graph = EffectPackage.Graph()
            for (index, name) in (entry["curves"] as? [String] ?? []).enumerated() {
                guard names[name] == .curve else {
                    throw JSONShapeError(message: "\"\(name)\" isn't one of its curve controls", path: "graph.curves[\(index)]")
                }
                graph.curves.append(ControlKind(package: package, control: name))
            }
            let handles = entry["handles"] as? [[String: Any]] ?? []
            for (index, channel) in (entry["levels"] as? [[String: Any]] ?? []).enumerated() {
                let path = "graph.levels[\(index)]"
                guard graph.curves.isEmpty, handles.isEmpty else {
                    throw JSONShapeError(message: "A graph with levels draws no line, so it has no curves or handles", path: path)
                }
                func control(_ key: String) throws -> ControlKind {
                    let name = channel[key] as! String
                    guard names[name] == .number else {
                        throw JSONShapeError(message: "\"\(name)\" isn't one of its number controls", path: path + "." + key)
                    }
                    return ControlKind(package: package, control: name)
                }
                graph.levels.append(EffectPackage.Graph.Levels(
                    name: channel["name"] as! String, tint: (channel["tint"] as? String).flatMap(CurveTint.init(rawValue:)) ?? .white,
                    inputBlack: try control("inputBlack"), gamma: try control("gamma"), inputWhite: try control("inputWhite"),
                    outputBlack: try control("outputBlack"), outputWhite: try control("outputWhite")
                ))
            }
            guard handles.isEmpty || (names["x"] == nil && names["y"] == nil) else {
                throw JSONShapeError(message: "A handle's sets read x and y as where it is dragged to, so no control can be called x or y", path: "graph.handles")
            }
            var dragged = names
            dragged["x"] = .number
            dragged["y"] = .number
            func number(_ text: String, _ names: [String: EffectExpression.ValueType], _ path: String) throws -> EffectExpression {
                let parsed: EffectExpression
                do {
                    parsed = try EffectExpression(text, names: names)
                } catch {
                    throw JSONShapeError(message: error.message, path: path)
                }
                guard parsed.type == .number else { throw JSONShapeError(message: "Expected one number, not \(parsed.type.noun)", path: path) }
                return parsed
            }
            for (index, handle) in handles.enumerated() {
                let path = "graph.handles[\(index)]"
                guard let given = handle["set"] as? [String: Any], !given.isEmpty else {
                    throw JSONShapeError(message: "Expected an object naming the controls a drag sets", path: path + ".set")
                }
                var sets: [(control: ControlKind, value: EffectExpression)] = []
                for (control, value) in given.sorted(by: { $0.key < $1.key }) {
                    let place = path + ".set." + control
                    guard names[control] == .number else {
                        throw JSONShapeError(message: "\"\(control)\" isn't one of its number controls", path: place)
                    }
                    guard let text = value as? String else { throw JSONShapeError(message: "Expected text", path: place) }
                    sets.append((ControlKind(package: package, control: control), try number(text, dragged, place)))
                }
                graph.handles.append(EffectPackage.Graph.Handle(
                    name: handle["name"] as! String,
                    x: try number(handle["x"] as! String, names, path + ".x"), y: try number(handle["y"] as! String, names, path + ".y"),
                    sets: sets
                ))
            }
            return graph
        }

        /// The viewer's handles and guides `entry` describes. Places are
        /// expressions of the controls; a handle's sets name number,
        /// vector and point controls, or one part of one (`spotSize.x`),
        /// and read the controls and `x` and `y`, where it is dragged to.
        private func viewer(_ entry: [String: Any], package: String, names: [String: EffectExpression.ValueType]) throws -> EffectPackage.Viewer {
            var viewer = EffectPackage.Viewer()
            let handles = entry["handles"] as? [[String: Any]] ?? []
            guard handles.isEmpty || (names["x"] == nil && names["y"] == nil) else {
                throw JSONShapeError(message: "A handle's sets read x and y as where it is dragged to, so no control can be called x or y", path: "viewer.handles")
            }
            var dragged = names
            dragged["x"] = .number
            dragged["y"] = .number
            func parsed(_ text: String, _ names: [String: EffectExpression.ValueType], _ path: String) throws -> EffectExpression {
                do {
                    return try EffectExpression(text, names: names)
                } catch {
                    throw JSONShapeError(message: error.message, path: path)
                }
            }
            func number(_ text: String, _ names: [String: EffectExpression.ValueType], _ path: String) throws -> EffectExpression {
                let expression = try parsed(text, names, path)
                guard expression.type == .number else { throw JSONShapeError(message: "Expected one number, not \(expression.type.noun)", path: path) }
                return expression
            }
            /// `[x, y]`, or one expression giving two numbers.
            func place(_ value: Any?, _ path: String) throws -> EffectPackage.Viewer.Place {
                if let pair = value as? [Any] {
                    guard pair.count == 2, let x = pair[0] as? String, let y = pair[1] as? String else {
                        throw JSONShapeError(message: "Expected a place: [x, y], two expressions, or one giving two numbers", path: path)
                    }
                    return .pair(try number(x, names, path + "[0]"), try number(y, names, path + "[1]"))
                }
                guard let text = value as? String else {
                    throw JSONShapeError(message: "Expected a place: [x, y], two expressions, or one giving two numbers", path: path)
                }
                let expression = try parsed(text, names, path)
                guard expression.type == .vector(2) else { throw JSONShapeError(message: "Expected two numbers, not \(expression.type.noun)", path: path) }
                return .vector(expression)
            }

            if let given = entry["anchor"] as? [String: Any] {
                func control(_ key: String, _ type: EffectExpression.ValueType) throws -> ControlKind {
                    let name = given[key] as! String
                    guard names[name] == type else {
                        throw JSONShapeError(message: "Expected \(type.noun) control, and \"\(name)\" isn't one", path: "viewer.anchor." + key)
                    }
                    return ControlKind(package: package, control: name)
                }
                viewer.anchor = EffectPackage.Viewer.Anchor(
                    shape: EffectPackage.Viewer.Anchor.Shape(rawValue: given["shape"] as! String)!,
                    position: try control("position", .point), anchor: try control("anchor", .vector(2)),
                    size: try control("size", .vector(2)), angle: given["angle"] == nil ? nil : try control("angle", .number)
                )
            }

            for (index, handle) in handles.enumerated() {
                let path = "viewer.handles[\(index)]"
                guard let given = handle["set"] as? [String: Any], !given.isEmpty else {
                    throw JSONShapeError(message: "Expected an object naming the controls a drag sets", path: path + ".set")
                }
                var sets: [EffectPackage.Viewer.Setting] = []
                for (key, value) in given.sorted(by: { $0.key < $1.key }) {
                    let at = path + ".set." + key
                    var control = key
                    var component: Int?
                    if let dot = key.firstIndex(of: "."), let letter = key[key.index(after: dot)...].first,
                       key.index(after: dot) == key.index(before: key.endIndex) {
                        control = String(key[..<dot])
                        guard let part = EffectExpression.componentNames.firstIndex(of: letter) else {
                            throw JSONShapeError(message: "A part is .x, .y, .z or .w", path: at)
                        }
                        component = part
                    }
                    let count: Int
                    switch names[control] {
                    case .number?: count = 1
                    case .point?: count = 2
                    case .vector(let parts)?: count = parts
                    default: throw JSONShapeError(message: "\"\(control)\" isn't one of its number, vector or point controls", path: at)
                    }
                    if let component {
                        guard count > 1, component < count else {
                            throw JSONShapeError(message: "\"\(control)\" has no part .\(EffectExpression.componentNames[component])", path: at)
                        }
                    } else if count > 1 {
                        throw JSONShapeError(message: "\"\(control)\" has \(count) parts: set one at a time, as \(control).x", path: at)
                    }
                    guard let text = value as? String else { throw JSONShapeError(message: "Expected text", path: at) }
                    sets.append(EffectPackage.Viewer.Setting(
                        control: ControlKind(package: package, control: control), component: component, value: try number(text, dragged, at)
                    ))
                }
                viewer.handles.append(EffectPackage.Viewer.Handle(
                    name: handle["name"] as! String,
                    place: .pair(try number(handle["x"] as! String, names, path + ".x"), try number(handle["y"] as! String, names, path + ".y")),
                    sets: sets
                ))
            }

            for (index, value) in (entry["guides"] as? [Any] ?? []).enumerated() {
                let path = "viewer.guides[\(index)]"
                guard let guide = value as? [String: Any], guide.count == 1, let only = guide.first else {
                    throw JSONShapeError(message: "Expected one of line, polygon, ellipse or rectangle", path: path)
                }
                let kind = only.key, body = only.value
                let at = path + "." + kind
                switch kind {
                case "line", "polygon":
                    guard let list = body as? [Any], list.count >= 2 else {
                        throw JSONShapeError(message: "Expected a list of two or more places", path: at)
                    }
                    let places = try list.enumerated().map { try place($0.element, at + "[\($0.offset)]") }
                    viewer.guides.append(kind == "line" ? .line(places) : .polygon(places))
                case "ellipse", "rectangle":
                    guard let shape = body as? [String: Any], Set(shape.keys).isSubset(of: ["center", "size", "angle"]),
                          shape["center"] != nil, shape["size"] != nil
                    else {
                        throw JSONShapeError(message: "Expected center and size, and angle if it turns", path: at)
                    }
                    let center = try place(shape["center"], at + ".center"), size = try place(shape["size"], at + ".size")
                    let angle = try (shape["angle"]).map { value -> EffectExpression in
                        guard let text = value as? String else { throw JSONShapeError(message: "Expected text", path: at + ".angle") }
                        return try number(text, names, at + ".angle")
                    }
                    viewer.guides.append(kind == "ellipse" ? .ellipse(center: center, size: size, angle: angle) : .rectangle(center: center, size: size, angle: angle))
                default:
                    throw JSONShapeError(message: "\"\(kind)\" isn't a guide: line, polygon, ellipse or rectangle", path: path)
                }
            }
            return viewer
        }

        /// Each Core Image filter's input keys, by name, or nil for a name
        /// it has no filter by: looked up once, as making a filter only to
        /// ask is slow.
        private static let filterInputs = Mutex<[String: Set<String>?]>([:])

        private static func inputKeys(ofFilter name: String) -> Set<String>? {
            if let known = filterInputs.withLock({ $0[name] }) { return known }
            let keys = CIFilter(name: name).map { Set($0.inputKeys) }
            filterInputs.withLock { $0[name] = keys }
            return keys
        }

        /// The kernel's Metal source, which must be a file in the package
        /// and hold the function named: the name whole, then an opening
        /// parenthesis, so a misspelled one is caught here rather than when
        /// it is compiled.
        private func kernelSource(file: String, function: String) throws -> String {
            guard !file.isEmpty, !file.contains("/"), !file.hasPrefix(".") else {
                throw JSONShapeError(message: "\"\(file)\" isn't a file in the package", path: "kernel.file")
            }
            guard let source = try? String(contentsOf: url.appending(path: file), encoding: .utf8) else {
                throw JSONShapeError(message: "The package has no file \"\(file)\"", path: "kernel.file")
            }
            let call = "\\b" + NSRegularExpression.escapedPattern(for: function) + "\\s*\\("
            guard source.range(of: call, options: .regularExpression) != nil else {
                throw JSONShapeError(message: "\(file) has no function \"\(function)\"", path: "kernel.function")
            }
            return source
        }

        private func control(_ entry: [String: Any], package: String, path: String) throws -> ControlDefinition {
            let id = entry["id"] as! String
            guard EffectPackage.isValidControlID(id) else {
                throw JSONShapeError(message: "\"\(id)\" isn't a valid control ID: use letters and digits, starting with a letter", path: path + ".id")
            }
            guard !EffectExpression.reservedNames.contains(id) else {
                throw JSONShapeError(message: "\"\(id)\" is a name expressions already use", path: path + ".id")
            }
            let kind = ControlKind(package: package, control: id)
            let name = entry["name"] as! String
            let owner = EffectKind(package: package)
            let unit = (entry["unit"] as? String).flatMap { EffectPackageStore.units[$0] } ?? ""
            var range: ClosedRange<Double>?
            if let bounds = StrictJSON.numbers(entry["range"]), bounds.count == 2 {
                guard bounds[0] < bounds[1] else { throw JSONShapeError(message: "The range's start must be below its end", path: path + ".range") }
                range = bounds[0]...bounds[1]
            }
            func defaults() throws -> [Double] {
                guard let values = StrictJSON.numbers(entry["default"]) else {
                    throw JSONShapeError(message: "Expected a list of numbers", path: path + ".default")
                }
                return values
            }
            func checkDefaults(_ values: [Double], whole: Bool = false) throws {
                for value in values {
                    if let range, !range.contains(value) {
                        throw JSONShapeError(message: "The default \(value) is outside the range", path: path + ".default")
                    }
                    if whole, value != value.rounded() {
                        throw JSONShapeError(message: "The default must be a whole number", path: path + ".default")
                    }
                }
            }

            switch entry["type"] as! String {
            case "number":
                let whole = entry["whole"] as? Bool ?? false
                guard let value = StrictJSON.number(entry["default"]) else {
                    throw JSONShapeError(message: "Expected a number", path: path + ".default")
                }
                try checkDefaults([value], whole: whole)
                return ControlDefinition(
                    kind, name, owner, defaults: [value], unit: unit,
                    dragStep: StrictJSON.number(entry["step"]) ?? (whole ? 1 : Self.dragStep(unit)), range: range, isWhole: whole
                )
            case "vector":
                let components = entry["components"] as! [String]
                guard (2...4).contains(components.count) else {
                    throw JSONShapeError(message: "A vector has 2, 3 or 4 components", path: path + ".components")
                }
                let values = try defaults()
                guard values.count == components.count else {
                    throw JSONShapeError(message: "Expected a list of \(components.count) numbers, one per component", path: path + ".default")
                }
                try checkDefaults(values)
                return ControlDefinition(
                    kind, name, owner, defaults: values, unit: unit, dragStep: StrictJSON.number(entry["step"]) ?? Self.dragStep(unit),
                    range: range, componentNames: components
                )
            case "point":
                var definition = ControlDefinition(
                    kind, name, owner, defaults: StrictJSON.numbers(entry["default"]) ?? [0, 0], unit: " px", componentNames: ["Δx", "Δy"]
                )
                definition.isPoint = true
                definition.showsViewerHandle = entry["handle"] as? Bool ?? true
                return definition
            case "curve":
                let points = try (entry["default"] as? [Any])?.map { item in
                    guard let pair = StrictJSON.numbers(item), pair.count == 2 else {
                        throw JSONShapeError(message: "Expected a list of 2 numbers", path: path + ".default")
                    }
                    return ToneCurve.Point(x: pair[0], y: pair[1])
                }
                let curve = points.map(ToneCurve.init(points:)) ?? .identity
                if let points, curve.points != points {
                    throw JSONShapeError(
                        message: "A curve's points go from left to right, at least \(ToneCurve.minimumGap) apart, within 0 to 1, two or more",
                        path: path + ".default"
                    )
                }
                let tint = (entry["tint"] as? String).flatMap(CurveTint.init(rawValue:)) ?? .white
                return ControlDefinition(kind, name, owner, curve: curve, tint: tint)
            case "color":
                var values = try defaults()
                guard values.count == 3 || values.count == 4 else {
                    throw JSONShapeError(message: "Expected red, green and blue, and alpha if not 1", path: path + ".default")
                }
                guard values.allSatisfy({ (0...1).contains($0) }) else {
                    throw JSONShapeError(message: "A color's components are from 0 to 1", path: path + ".default")
                }
                if values.count == 3 { values.append(1) }
                return ControlDefinition(kind, name, owner, defaults: values, dragStep: 0.01, range: 0...1, isColor: true)
            default:
                let options = (entry["options"] as! [[String: String]]).map { (id: $0["id"]!, name: $0["name"]!) }
                guard !options.isEmpty else { throw JSONShapeError(message: "A choice needs options", path: path + ".options") }
                guard Set(options.map(\.id)).count == options.count else {
                    throw JSONShapeError(message: "Two options have the same ID", path: path + ".options")
                }
                let choice = entry["default"] as! String
                guard options.contains(where: { $0.id == choice }) else {
                    throw JSONShapeError(message: "The default \"\(choice)\" isn't one of the options", path: path + ".default")
                }
                var definition = ControlDefinition(kind, name, owner)
                definition.choiceOptions = options
                definition.defaultChoice = choice
                return definition
            }
        }

        private func valueType(_ type: String, _ control: ControlDefinition) -> EffectExpression.ValueType {
            switch type {
            case "number": .number
            case "point": .point
            case "choice": .choice
            case "curve": .curve
            default: .vector(control.defaultValues.count)
            }
        }

        /// How far one point of dragging moves a value in `unit`: speeds and
        /// factors by hundredths, seconds by tenths, the rest by one.
        private static func dragStep(_ unit: String) -> Double {
            switch unit {
            case " /s", " turns/s", "×": 0.01
            case " s": 0.1
            default: 1
            }
        }
    }
}

extension String {
    /// The manifest with its ID, name and version those of a copy: each the
    /// first of its key, as the top level's come before the controls'. It
    /// is `certain` when each was found once, so the edit can only have
    /// been of the top level's.
    func renamed(id: (old: String, new: String), name: (old: String, new: String)) -> (text: String, certain: Bool) {
        func quoted(_ text: String) -> String { String(data: try! JSONEncoder().encode(text), encoding: .utf8)! }
        var text = self
        func replaceFirst(_ pattern: String, with replacement: String) -> Bool {
            let found = text.ranges(of: try! Regex(pattern))
            guard let first = found.first else { return false }
            text.replaceSubrange(first, with: replacement)
            return found.count == 1
        }
        var certain = true
        for (key, old, new) in [("id", quoted(id.old), quoted(id.new)), ("name", quoted(name.old), quoted(name.new))] {
            certain = replaceFirst("\"\(key)\"\\s*:\\s*" + NSRegularExpression.escapedPattern(for: old), with: "\"\(key)\": \(new)") && certain
        }
        certain = replaceFirst(#""version"\s*:\s*\d+"#, with: #""version": 1"#) && certain
        return (text, certain)
    }
}

private struct EffectPackageError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
