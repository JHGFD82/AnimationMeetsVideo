import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers

/// The subject mattes made from footage (docs/subject-mask.md), one per
/// frame of a file: what the compositor cuts with. A matte belongs to the
/// footage, not to a clip, so it follows the clip through any speed,
/// reversed or placed twice.
///
/// Kept in the user's Caches folder, beside the stereo copies, since they
/// can be made again and footage is often shared by projects: a folder
/// per file, named from its path, size and date, so a replaced file's
/// mattes are never read for it; a PNG per frame, numbered as the
/// compositor counts the file's frames (`frame(at:frameDuration:)`).
/// Reads are synchronous, for the compositor, which draws a frame at once.
final class SubjectMaskStore: Sendable {
    static let shared = SubjectMaskStore(root: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appending(path: "AnimationMeetsVideo/SubjectMasks", directoryHint: .isDirectory))

    let root: URL

    private struct State {
        /// Decoded mattes, most recently used last.
        var pictures: [String: CGImage] = [:]
        var order: [String] = []
        /// The frames each folder holds, read once.
        var frames: [String: Set<Int>] = [:]
        /// Each folder's outcomes, read once (`outcomes(of:)`).
        var outcomes: [String: [Int: String]] = [:]
        /// Bumped by every write, for whatever shows or keys mattes.
        var version = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    /// About 130 MB of 1080p mattes.
    static let keptPictures = 64

    init(root: URL) {
        self.root = root
    }

    /// The frame of a file a moment of it falls in: `seconds` into the
    /// file, its frames `frameDuration` long.
    static func frame(at seconds: Double, frameDuration: Double) -> Int {
        guard frameDuration > 0 else { return 0 }
        return Int((seconds / frameDuration + 1e-6).rounded(.down))
    }

    /// Raised when the engine finds different mattes, so those made before
    /// are made again. 2: made from the ProRes copies, not the originals.
    /// 3: steadied (`SubjectSteadying`). 4: repaired frames kept to
    /// Vision's matte (`SubjectMasker.anchored`). 5: the still background
    /// taken out (`SubjectPlate`). 6: tips Vision rounds off taken back,
    /// and their points drawn on (`SubjectMasker.tips`, `pointed`).
    /// 7: frames judged by the frames near them, not the whole shot's
    /// (`SubjectMasker.judgedWithin`).
    static let engineVersion = 7

    /// The folder of `url`'s mattes as the file is now; nil when it can't
    /// be read.
    func folder(for url: URL) -> URL? {
        guard let stamp = FileStamp(url: url) else { return nil }
        let identity = "\(url.standardizedFileURL.path)\n\(stamp.byteCount)\n\(stamp.modified ?? 0)\n\(Self.engineVersion)"
        let digest = SHA256.hash(data: Data(identity.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return root.appending(path: digest, directoryHint: .isDirectory)
    }

    var version: Int { state.withLock { $0.version } }

    /// When frame `frame` of `url`'s matte was last written, as seconds
    /// since 1970; nil while it has none. For a render's key, so a frame
    /// whose matte is made again, after a fix, is drawn again.
    func stamp(of url: URL, frame: Int) -> Double? {
        guard let folder = folder(for: url), frames(in: folder).contains(frame) else { return nil }
        let values = try? Self.file(frame, in: folder).resourceValues(forKeys: [.contentModificationDateKey])
        return values?.contentModificationDate?.timeIntervalSince1970
    }

    /// The matte of frame `frame` of `url` as values, at the size it was
    /// made; nil when it hasn't been.
    func values(of url: URL, frame: Int) -> SubjectMatte? {
        guard let picture = matte(of: url, frame: frame) else { return nil }
        return SubjectMatte(picture, width: picture.width, height: picture.height)
    }

    /// Keeps how each frame of a stretch (`SubjectMaskMaker.Stretch.place`)
    /// came by its matte (`SubjectMasker.Outcome`), replacing what was kept
    /// for it before.
    func writeOutcomes(_ outcomes: [Int: String], for place: String, of url: URL) throws {
        guard let folder = folder(for: url) else { throw CocoaError(.fileReadNoSuchFile) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: outcomes.map { (String($0.key), $0.value) }))
        try data.write(to: folder.appending(path: "outcomes-\(place).json"), options: .atomic)
        state.withLock { $0.outcomes[folder.path] = nil }
    }

    /// How each frame of `url` made so far came by its matte, by frame.
    func outcomes(of url: URL) -> [Int: String] {
        guard let folder = folder(for: url) else { return [:] }
        if let known = state.withLock({ $0.outcomes[folder.path] }) { return known }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var outcomes: [Int: String] = [:]
        for name in names where name.hasPrefix("outcomes-") && name.hasSuffix(".json") {
            guard let data = try? Data(contentsOf: folder.appending(path: name)),
                  let read = try? JSONDecoder().decode([String: String].self, from: data)
            else { continue }
            for (frame, outcome) in read { if let frame = Int(frame) { outcomes[frame] = outcome } }
        }
        let found = outcomes
        state.withLock { $0.outcomes[folder.path] = found }
        return found
    }

    /// The frames of `url` that have mattes.
    func frames(of url: URL) -> Set<Int> {
        guard let folder = folder(for: url) else { return [] }
        return frames(in: folder)
    }

    private func frames(in folder: URL) -> Set<Int> {
        if let known = state.withLock({ $0.frames[folder.path] }) { return known }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let found = Set(names.compactMap { $0.hasSuffix(".png") ? Int($0.dropLast(4)) : nil })
        state.withLock { $0.frames[folder.path] = found }
        return found
    }

    /// Frame `frame` of `url`'s matte, white where the subject is; nil when
    /// it hasn't been made.
    func matte(of url: URL, frame: Int) -> CGImage? {
        guard let folder = folder(for: url), frames(in: folder).contains(frame) else { return nil }
        let file = Self.file(frame, in: folder)
        if let kept = state.withLock({ state -> CGImage? in
            guard let picture = state.pictures[file.path] else { return nil }
            state.order.removeAll { $0 == file.path }
            state.order.append(file.path)
            return picture
        }) {
            return kept
        }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let picture = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        state.withLock { state in
            state.pictures[file.path] = picture
            state.order.append(file.path)
            while state.order.count > Self.keptPictures {
                state.pictures[state.order.removeFirst()] = nil
            }
        }
        return picture
    }

    /// Keeps `matte` as frame `frame` of `url`.
    func write(_ matte: SubjectMatte, of url: URL, frame: Int) throws {
        guard let folder = folder(for: url) else { throw CocoaError(.fileReadNoSuchFile) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = Self.file(frame, in: folder)
        // Written beside it and moved into place, so a read never finds
        // half a file.
        let partial = folder.appending(path: ".\(frame)-\(UUID().uuidString).png")
        try Self.png(matte, to: partial)
        _ = try FileManager.default.replaceItemAt(file, withItemAt: partial)
        state.withLock { state in
            // Read from the folder before this one is added, if not yet.
            if state.frames[folder.path] != nil { state.frames[folder.path]?.insert(frame) }
            state.pictures[file.path] = nil
            state.order.removeAll { $0 == file.path }
            state.version += 1
        }
    }

    /// Whether every frame of the stretch `name` (`SubjectMaskMaker.Stretch.name`)
    /// of `url` has its matte: a frame Vision finds nothing in has an empty
    /// one, so only this says a stretch is done.
    func isMade(_ name: String, of url: URL) -> Bool {
        guard let folder = folder(for: url) else { return false }
        return FileManager.default.fileExists(atPath: folder.appending(path: "made-\(name)").path)
    }

    func markMade(_ name: String, of url: URL) throws {
        guard let folder = folder(for: url) else { throw CocoaError(.fileReadNoSuchFile) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appending(path: "made-\(name)"))
    }

    /// Forgets every matte of `url`.
    func remove(_ url: URL) {
        guard let folder = folder(for: url) else { return }
        try? FileManager.default.removeItem(at: folder)
        state.withLock { state in
            state.frames[folder.path] = nil
            state.outcomes[folder.path] = nil
            for path in state.pictures.keys where path.hasPrefix(folder.path) { state.pictures[path] = nil }
            state.order.removeAll { $0.hasPrefix(folder.path) }
            state.version += 1
        }
    }

    private static func file(_ frame: Int, in folder: URL) -> URL {
        folder.appending(path: "\(frame).png")
    }

    private static func png(_ matte: SubjectMatte, to url: URL) throws {
        guard let provider = CGDataProvider(data: Data(matte.values) as CFData),
              let picture = CGImage(
                  width: matte.width, height: matte.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: matte.width,
                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ),
              let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(target, picture, nil)
        guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
    }
}
