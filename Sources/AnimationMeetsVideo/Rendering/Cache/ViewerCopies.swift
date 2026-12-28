import AVFoundation
import CoreMedia
import CryptoKit
import Foundation
import os

/// The ProRes copies a build draws from instead of the original files
/// (`CompositionExporter.buildComposedTimeline`): by original file, the
/// stretches of it each copy holds.
struct ViewerCopyIndex: Equatable, Sendable {
    struct Copy: Equatable, Sendable {
        /// The original file's times it holds.
        var range: CMTimeRange
        var url: URL
        /// The original's time of the copy's first frame, which is at 0 in
        /// the copy: a frame's time in the copy is its time in the original
        /// less this.
        var offset: CMTime
    }

    var copies: [URL: [Copy]] = [:]

    /// A copy of `original` holding all of `range`, if there is one.
    func copy(of original: URL, covering range: CMTimeRange) -> Copy? {
        // Standardizing asks the file system; the files a project's clips
        // name are standardized already.
        (copies[original] ?? copies[original.standardizedFileURL])?.first { $0.range.containsTimeRange(range) }
    }

    /// `range` of `original` cut where the copies holding it start and end,
    /// in order, each with the copy that holds it, or nil where none does
    /// and the original is read. A clip's footage reaching from one scene
    /// into the next is read from each scene's copy in turn.
    func parts(of original: URL, over range: CMTimeRange) -> [(range: CMTimeRange, copy: Copy?)] {
        guard let held = copies[original.standardizedFileURL], !held.isEmpty, range.duration > .zero else {
            return [(range, nil)]
        }
        var parts: [(range: CMTimeRange, copy: Copy?)] = []
        var cursor = range.start
        while cursor < range.end {
            // Of the copies holding the moment, the one reaching furthest.
            let holding = held.filter { $0.range.start <= cursor && cursor < $0.range.end }
                .max { $0.range.end < $1.range.end }
            let end: CMTime
            if let holding {
                end = CMTimeMinimum(holding.range.end, range.end)
            } else {
                let next = held.map(\.range.start).filter { $0 > cursor }.min()
                end = next.map { CMTimeMinimum($0, range.end) } ?? range.end
            }
            let part = CMTimeRange(start: cursor, end: end)
            if let last = parts.last, last.copy == nil, holding == nil {
                parts[parts.count - 1].range = last.range.union(part)
            } else {
                parts.append((part, holding))
            }
            cursor = end
        }
        return parts
    }

    var isEmpty: Bool { copies.isEmpty }

    /// Only the copies of `files`: what a picture of them is read from,
    /// so that it isn't made again for a copy of another file.
    func of(_ files: Set<URL>) -> ViewerCopyIndex {
        let wanted = Set(files.map(\.standardizedFileURL))
        return ViewerCopyIndex(copies: copies.filter { wanted.contains($0.key) })
    }
}

/// ProRes copies of the footage a project's timelines use, which every
/// timeline path draws from: the viewer, the scrub cache, background
/// renders and export (docs/rendering.md, "ProRes clip copies"; D14 in
/// code-review-notes.md). Long-GOP footage decodes a frame only from the
/// keyframe before it, ProRes frame by frame.
///
/// - **What is copied**: the whole of each browser clip (a scene, or the
///   whole file before it has scenes) a timeline clip uses any of, so a
///   trim widened later finds its frames copied; of every codec but
///   ProRes, at the file's own size and frame times, ProRes 422 (422 HQ
///   for footage deeper than 8 bits or HDR, 4444 for footage with
///   transparency), in `Cache/ViewerCopies/` in the package.
/// - **Exact timing**: a copy keeps every frame's time as it is in the
///   original, less the time of its first frame (the writer starts the
///   movie at its first frame), which it records; it is only used once
///   the frame times read back from it, plus that, are those that were
///   written, which were the original's.
/// - **When**: one at a time, in the background, from the moment a clip
///   is placed; playing stops the one being made, to start again when it
///   stops. An export makes what is missing at once (`makeAll`).
/// - **Made again at will**: a copy no clip uses any more, or of a file
///   replaced since (its size or date changed), is deleted.
/// - **Long videos wait**: a video whose scenes aren't detected is copied
///   whole, and a whole copy of more than `wholeCopyLimit` seconds is
///   held back until the person agrees to it (`allowWholeCopies`) or the
///   scenes arrive. Meanwhile the parts its clips play are copied, with a
///   little each side (`playedParts`): at once while they add up to no
///   more than that limit, and for a movie export however long they are.
///   Which assets have more than that to copy is `awaitingAgreement`,
///   which the editor asks about (`LongVideoCopyPrompt`).
@MainActor
@Observable
final class ViewerCopies {
    /// Bumped whenever the copies a build may use change, so the viewer
    /// builds again.
    private(set) var version = 0
    private(set) var bytesOnDisk: Int64 = 0
    /// The file being copied and how far along, 0...1.
    private(set) var progressNote: (name: String, progress: Double)?
    /// The video assets, in timeline order, whose whole-file copies are
    /// held back for an answer: each has more than `wholeCopyLimit` played,
    /// has no detected scenes, and isn't copied yet. Empty for a manager that
    /// doesn't make its package's copies.
    private(set) var awaitingAgreement: [UUID] = []

    /// Whether a wanted copy was stopped, or isn't started, because the
    /// disk is too full for it (`CacheSpace`): its clips are read from the
    /// original meanwhile. The editor says so.
    private(set) var isShortOfSpace = false
    /// The copies stopped for want of room and about how many bytes each
    /// takes whole, so none is tried again until it would fit.
    @ObservationIgnored private var tooLarge: [(want: Wanted, bytes: Int64)] = []
    /// The bytes free on the disk a folder is on; stood in for by tests.
    @ObservationIgnored var freeSpace: @Sendable (URL) -> Int64? = CacheSpace.free(at:)

    /// How long, in seconds, a copy of a whole video with no detected
    /// scenes may be before it waits to be agreed to: about 3 GB of ProRes
    /// 422 at 1080p, and far more at 4K.
    nonisolated static let wholeCopyLimit: Double = 180

    /// The copies a build may use now.
    @ObservationIgnored private(set) var index = ViewerCopyIndex()
    /// Called when `index` changes, after it has.
    @ObservationIgnored var onIndexChanged: (() -> Void)?
    /// Stretches copied besides the clips' scenes, never held back for an
    /// answer: those Subject Masks make their mattes from, which a long
    /// video whose whole copy waits for agreement would otherwise never
    /// have (`SubjectMaskMaker.copiesWanted`).
    @ObservationIgnored var alsoWanted: (EditingProject, [UUID: ChangeScoreTrack]) -> [Wanted] = { _, _ in [] }

    /// Each video asset's change scores, which its scenes are found from;
    /// an asset with none yet is one scene, the whole file.
    @ObservationIgnored var sceneTracks: () -> [UUID: ChangeScoreTrack] = { [:] }

    /// The package the copies are kept in; nil stops everything.
    @ObservationIgnored var packageURL: URL? {
        didSet {
            guard packageURL != oldValue else { return }
            job?.cancel()
            if let oldValue { Self.release(oldValue, by: self) }
            isOwner = packageURL.map { Self.claim($0, by: self) } ?? false
            sizes = [:]
            records = packageURL.map { Self.readRecords(in: $0) } ?? []
            // What is held depends on the copies already made, and on
            // whether this manager is the one making them.
            if let lastProject {
                take(Self.stretches(in: lastProject, sceneTracks: sceneTracks()), from: lastProject)
            }
            refresh()
        }
    }

    /// The manager making each package's copies: the first to take it. A
    /// second window on the same project only reads what that one makes,
    /// so two never write one index.
    private static var owners: [URL: ObjectIdentifier] = [:]

    /// Whether `copies` is the one making `package`'s, having asked.
    private static func claim(_ package: URL, by copies: ViewerCopies) -> Bool {
        let key = package.standardizedFileURL
        if owners[key] == nil { owners[key] = ObjectIdentifier(copies) }
        return owners[key] == ObjectIdentifier(copies)
    }

    private static func release(_ package: URL, by copies: ViewerCopies) {
        let key = package.standardizedFileURL
        if owners[key] == ObjectIdentifier(copies) { owners[key] = nil }
    }

    /// Whether this manager makes and deletes its package's copies, settled
    /// as it takes the package.
    @ObservationIgnored private var isOwner = false

    init() {}

    isolated deinit {
        if let packageURL { Self.release(packageURL, by: self) }
    }

    /// How much the copies in `packageURL` take on disk.
    nonisolated static func bytes(in packageURL: URL) -> Int64 {
        let folder = folder(in: packageURL)
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// A stretch of a file a copy should hold.
    struct Wanted: Hashable {
        var original: URL
        var name: String
        var range: CMTimeRange
        /// The asset it is footage of.
        var assetID: UUID = UUID()
        /// A whole video with no detected scenes, longer than
        /// `wholeCopyLimit`: copied only once agreed to.
        var needsAgreement = false
    }

    /// A copy made, as the index file keeps it.
    struct Record: Codable, Equatable {
        var file: String
        var original: String
        var stamp: FileStamp
        var start: Double
        var end: Double
        var timescale: Int32
        /// The original's time of the copy's first frame, exactly.
        var offsetValue: Int64
        var offsetTimescale: Int32
        /// The stretch's ends exactly, each in its own timescale. From
        /// `start` and `end` on one timescale, ends whose timescales share
        /// no multiple that fits came back a nanosecond inside the stretch
        /// wanted, which then never counted as held and was copied again
        /// and again (F96). Missing in an index written before; `start` and
        /// `end` are used then.
        var startValue: Int64? = nil
        var startTimescale: Int32? = nil
        var endValue: Int64? = nil
        var endTimescale: Int32? = nil

        var offset: CMTime { CMTime(value: offsetValue, timescale: offsetTimescale) }

        /// Whether it names a file of the folder itself and times that fit.
        var isSound: Bool {
            let plainName = !file.isEmpty && file != "." && file != ".." && !file.contains("/") && !file.hasPrefix(".")
            func fits(_ seconds: Double) -> Bool {
                seconds.isFinite && abs(seconds * Double(timescale)) < Double(1 << 52)
            }
            let exact = exactRange.map { $0.start <= $0.end } ?? true
            return plainName && timescale > 0 && offsetTimescale > 0 && fits(start) && fits(end) && start <= end && exact
        }

        /// The ends as kept exactly, when they were and are valid.
        private var exactRange: CMTimeRange? {
            guard let startValue, let startTimescale, let endValue, let endTimescale, startTimescale > 0, endTimescale > 0
            else { return nil }
            return CMTimeRange(
                start: CMTime(value: startValue, timescale: startTimescale), end: CMTime(value: endValue, timescale: endTimescale)
            )
        }

        var range: CMTimeRange {
            if let exactRange { return exactRange }
            return CMTimeRange(
                start: CMTime(value: CMTimeValue((start * Double(timescale)).rounded()), timescale: timescale),
                end: CMTime(value: CMTimeValue((end * Double(timescale)).rounded()), timescale: timescale)
            )
        }
    }

    @ObservationIgnored private var records: [Record] = [] { didSet { noteUnmade() } }
    @ObservationIgnored private var wanted: [Wanted] = [] { didSet { noteUnmade() } }

    /// The stretches wanted that no copy holds yet: their clips are drawn
    /// from the original until it is made, which can show a stale frame
    /// while scrubbing, so the viewer says so and the timeline marks them.
    /// Empty for a manager that doesn't make its package's copies.
    private(set) var unmade: [Wanted] = []
    /// Called when `unmade` changes.
    @ObservationIgnored var onUnmadeChanged: (() -> Void)?

    private func noteUnmade() {
        let now = isOwner ? missing : []
        guard now != unmade else { return }
        unmade = now
        onUnmadeChanged?()
    }

    /// The stretches wanted whose copy is made but that a build reading
    /// `shown`, the viewer's, still reads from the original: their clips
    /// wait for the viewer's next build. Nothing when no build is shown
    /// yet, and for a manager that doesn't make its package's copies.
    func unshown(in shown: ViewerCopyIndex?) -> [Wanted] {
        guard isOwner, let shown else { return [] }
        let unmade = Set(unmade)
        return wanted.filter { !unmade.contains($0) && shown.copy(of: $0.original, covering: $0.range) == nil }
    }
    /// Assets the person agreed to copy whole, scenes or not.
    @ObservationIgnored private var wholeCopiesAllowed: Set<UUID> = []
    /// Assets a movie export has played: the parts of them clips play are
    /// copied without asking for the rest of this session, however long.
    @ObservationIgnored private var partsAllowed: Set<UUID> = []
    /// The project `wanted` was last taken from, to take it again when an
    /// agreement changes what is held.
    @ObservationIgnored private var lastProject: EditingProject?
    @ObservationIgnored private var isPlaying = false
    @ObservationIgnored private var job: Task<Void, Never>?
    /// The stretch `job` is copying.
    @ObservationIgnored private var making: Wanted?
    /// What the viewer's notice waits for (`showing`).
    @ObservationIgnored private var shown: (original: URL, time: CMTime)?
    /// Exports waiting on `makeAll`: while any is, copying goes on even
    /// while playing.
    @ObservationIgnored private var urgent = 0
    /// Whether the copy under way waits where it is (`holdIfPlaying`).
    @ObservationIgnored private let hold = OSAllocatedUnfairLock(initialState: false)
    /// Told how far the copy being made is, 0...1, while `makeAll` waits.
    @ObservationIgnored private var onProgress: ((Double) -> Void)?

    /// Takes what `project` uses: deletes the copies no longer wanted and
    /// starts making the missing ones, stopping one no longer wanted.
    func update(project: EditingProject) {
        take(allWanted(in: project), from: project)
        if let making, !wanted.contains(making) { job?.cancel() }
        // Another file in a copy's footage's place: the copy goes now, or
        // the build this edit asks for would draw the file it replaced.
        if noteFootage(of: project) { return refresh() }
        guard let packageURL else { return setIndex(ViewerCopyIndex()) }
        if isOwner, dropCopies(in: packageURL) { publish(in: packageURL) }
        startIfNeeded()
        checkFiles()
    }

    /// The stamp each of the project's files was last accepted with.
    @ObservationIgnored private var footage: [URL: FileStamp] = [:]

    /// Whether a file of the project last noted has been accepted anew in
    /// `project`, as one replaced at its place is.
    private func noteFootage(of project: EditingProject) -> Bool {
        var now: [URL: FileStamp] = [:]
        for clip in project.clips {
            if let url = clip.url, let stamp = clip.acceptedStamp { now[url] = stamp }
        }
        let before = footage
        footage = now
        return now.contains { url, stamp in before[url].map { $0 != stamp } ?? false }
    }

    /// Lets the whole of each of `assetIDs` be copied though its scenes
    /// aren't detected, for the rest of this session: the person agreed
    /// to the size.
    func allowWholeCopies(of assetIDs: [UUID]) {
        wholeCopiesAllowed.formUnion(assetIDs)
        guard let lastProject else { return }
        update(project: lastProject)
    }

    /// The clips' scenes, then what is also wanted.
    private func allWanted(in project: EditingProject) -> [Wanted] {
        let tracks = sceneTracks()
        return Self.stretches(in: project, sceneTracks: tracks) + alsoWanted(project, tracks)
    }

    /// Makes `all` what is wanted, with the played parts of a long video in
    /// place of its whole copy until that is agreed to; one with more than
    /// `wholeCopyLimit` of parts goes to `awaitingAgreement` instead. What a
    /// copy already holds stays wanted: left out, the copy would be
    /// deleted as unused.
    private func take(_ all: [Wanted], from project: EditingProject) {
        lastProject = project
        var held: [UUID] = []
        func isCopied(_ want: Wanted) -> Bool {
            records.contains { $0.original == want.original.path && $0.range.containsTimeRange(want.range) }
        }
        wanted = all.flatMap { want -> [Wanted] in
            guard want.needsAgreement, !wholeCopiesAllowed.contains(want.assetID), !isCopied(want) else { return [want] }
            let parts = Self.playedParts(of: want, in: project)
            let length = parts.reduce(0) { $0 + $1.range.duration.seconds }
            if partsAllowed.contains(want.assetID) || length <= Self.wholeCopyLimit { return parts }
            if !held.contains(want.assetID) { held.append(want.assetID) }
            return parts.filter(isCopied)
        }
        leaveOutWhatWontFit()
        // Another window's manager doesn't copy, so it has nothing to ask.
        if !isOwner { held = [] }
        if held != awaitingAgreement { awaitingAgreement = held }
    }

    /// Takes the copies that ran out of room out of what is wanted, until
    /// the disk has room for them.
    private func leaveOutWhatWontFit() {
        guard !tooLarge.isEmpty, let packageURL else {
            if isShortOfSpace { isShortOfSpace = false }
            return
        }
        let room = freeSpace(packageURL).map { $0 - CacheSpace.reserve } ?? .max
        tooLarge.removeAll { $0.bytes <= room || !wanted.contains($0.want) }
        wanted.removeAll { want in tooLarge.contains { $0.want == want } }
        if isShortOfSpace != !tooLarge.isEmpty { isShortOfSpace = !tooLarge.isEmpty }
    }

    /// Playing holds the copy being made where it is, unless an export
    /// waits for it, and starts no other; pausing lets it go on. Stopped
    /// instead, a copy started again from its first frame after each
    /// play, and one longer than the pauses between plays was never made
    /// (code-review-notes.md, F202).
    func setPlaying(_ playing: Bool) {
        isPlaying = playing
        holdIfPlaying()
        if !playing { startIfNeeded() }
    }

    /// Holds the copy under way while playing and no export waits.
    private func holdIfPlaying() {
        let held = isPlaying && urgent == 0
        hold.withLock { $0 = held }
    }

    /// Whether every copy wanted is made, or can't be: what background
    /// renders wait for, so they are drawn from the copies. True for a
    /// manager that doesn't make its package's copies, or has no package.
    var isSettled: Bool {
        guard packageURL != nil, isOwner else { return true }
        return unmade.isEmpty
    }

    /// Makes every copy `project` needs that is missing, at once, and
    /// returns the copies then held: what an export draws from. Of a long
    /// video held back for an answer, the parts played are made without
    /// one if the timeline exported, `timelineID`, plays it: compressed
    /// footage is never exported from for want of an answer. A stretch
    /// that can't be copied is left out, and the build reads its original,
    /// which the export then says (`CompositionExporter.export`).
    /// Cancelling the calling task stops waiting; the copy under way goes
    /// on in the background unless playing.
    func makeAll(
        for project: EditingProject, playing timelineID: UUID? = nil, progress: @escaping (Double) -> Void = { _ in }
    ) async throws -> ViewerCopyIndex {
        let played = project.filesPlayed(in: timelineID ?? project.rootTimelineID)
        let exported = project.clips.filter { clip in clip.url.map { played.contains($0) } ?? false }
        partsAllowed.formUnion(exported.map(\.id))
        take(allWanted(in: project), from: project)
        refresh()
        guard packageURL != nil, isOwner else { return index }
        urgent += 1
        holdIfPlaying()
        defer {
            urgent -= 1
            onProgress = nil
            holdIfPlaying()
        }
        // The copy under way is still missing until it is made.
        let total = max(unmade.count, 1)
        var waited = 0
        while true {
            try Task.checkCancellation()
            if job == nil { startIfNeeded() }
            guard let running = job else { break }
            let done = waited
            onProgress = { progress(min(1, (Double(done) + $0) / Double(total))) }
            progress(min(1, Double(done) / Double(total)))
            await running.value
            waited += 1
        }
        progress(1)
        return index
    }

    // MARK: Keeping

    /// The size of each copy found in the folder, by its file's name.
    @ObservationIgnored private var sizes: [String: Int64] = [:]
    /// The look at the files under way in the background (`checkFiles`).
    @ObservationIgnored private var check: Task<Void, Never>?

    /// What a look at a package's copies found.
    private struct Found: Sendable {
        /// The copies that can be used, and the size of each one's file, by
        /// its name.
        var records: [Record] = []
        var sizes: [String: Int64] = [:]
        /// The files of those that can't: gone, or of footage replaced since.
        var lost: Set<String> = []
    }

    /// Looks at the file of each of `records`, and of its footage; with
    /// none given, at those another window's manager has made, whose
    /// footage is that manager's to check.
    nonisolated private static func look(at records: [Record]?, in packageURL: URL) -> Found {
        let folder = folder(in: packageURL)
        var found = Found()
        // Once a file, not once for each scene copied from it.
        var stamps: [String: FileStamp?] = [:]
        for record in records ?? readRecords(in: packageURL) {
            if records != nil, stamps[record.original] == nil {
                stamps.updateValue(FileStamp(url: URL(fileURLWithPath: record.original)), forKey: record.original)
            }
            let isCurrent = records == nil || stamps[record.original] == .some(record.stamp)
            if isCurrent, let size = size(of: folder.appending(path: record.file)) {
                found.records.append(record)
                found.sizes[record.file] = size
            } else {
                found.lost.insert(record.file)
            }
        }
        return found
    }

    /// The bytes of the file at `url`; nil when there is none.
    nonisolated private static func size(of url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map { Int64($0) }
    }

    /// Looks at the files now, on the main actor, and takes what it finds:
    /// as a package is opened, an export asks, or footage was replaced.
    private func refresh() {
        // What it would find is older.
        check?.cancel()
        check = nil
        guard let packageURL else { return setIndex(ViewerCopyIndex()) }
        take(Self.look(at: isOwner ? records : nil, in: packageURL), in: packageURL)
    }

    /// Looks at the files in the background, for a copy or its footage
    /// changed outside the app. Every edit asks, and with a few hundred
    /// scenes copied the look held the main thread up each time (F240 in
    /// docs/code-review-notes.md); one asked for during another is that one.
    private func checkFiles() {
        guard check == nil, let packageURL, !isOwner || !records.isEmpty else { return }
        let records = isOwner ? records : nil
        check = Task { [weak self] in
            let found = await Task.detached(priority: .utility) { ViewerCopies.look(at: records, in: packageURL) }.value
            // Cancelled by `refresh`, which a change of package goes through.
            guard let self, !Task.isCancelled else { return }
            self.check = nil
            self.take(found, in: packageURL)
        }
    }

    /// Takes what a look found: drops the copies lost, rebuilds the index,
    /// and starts copying what is missing.
    private func take(_ found: Found, in packageURL: URL) {
        if isOwner {
            sizes.merge(found.sizes) { $1 }
            dropCopies(lost: found.lost, in: packageURL)
        } else {
            // Another window's manager makes this package's copies: take
            // what it has made, and touch nothing.
            sizes = found.sizes
            if records != found.records { records = found.records }
        }
        publish(in: packageURL)
        startIfNeeded()
    }

    /// Deletes the copies `lost`, by their files' names, and those that
    /// hold no stretch wanted. Whether there were any.
    @discardableResult
    private func dropCopies(lost: Set<String> = [], in packageURL: URL) -> Bool {
        guard !records.isEmpty else { return false }
        let used = Dictionary(grouping: wanted, by: { $0.original.path })
        let kept = records.filter { record in
            guard !lost.contains(record.file), let wants = used[record.original] else { return false }
            let range = record.range
            return wants.contains { $0.range.intersection(range).duration > .zero }
        }
        guard kept.count != records.count else { return false }
        let folder = Self.folder(in: packageURL), names = Set(kept.map(\.file))
        for record in records where !names.contains(record.file) {
            try? FileManager.default.removeItem(at: folder.appending(path: record.file))
            sizes[record.file] = nil
        }
        records = kept
        Self.writeRecords(kept, in: packageURL)
        return true
    }

    /// Keeps `made`, just copied from `original`, in place of the smaller
    /// copies of what it holds.
    private func keep(_ made: Record, of original: URL, in packageURL: URL) {
        let folder = Self.folder(in: packageURL)
        guard FileStamp(url: original) == made.stamp, let size = Self.size(of: folder.appending(path: made.file)) else {
            // Replaced while it was copied: copied again.
            try? FileManager.default.removeItem(at: folder.appending(path: made.file))
            return startIfNeeded()
        }
        let range = made.range
        records.removeAll { record in
            guard record.original == made.original, range.containsTimeRange(record.range) else { return false }
            try? FileManager.default.removeItem(at: folder.appending(path: record.file))
            sizes[record.file] = nil
            return true
        }
        sizes[made.file] = size
        records.append(made)
        Self.writeRecords(records, in: packageURL)
        // It may have been finished as the last clip using it went.
        dropCopies(in: packageURL)
        publish(in: packageURL)
        startIfNeeded()
    }

    /// Each record's original as the index knows it, once a file:
    /// standardizing a path asks the file system.
    @ObservationIgnored private var originals: [String: URL] = [:]

    private func original(_ path: String) -> URL {
        if let known = originals[path] { return known }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        originals[path] = url
        return url
    }

    /// Makes the copies found in the folder those builds may use, and
    /// counts what they take.
    private func publish(in packageURL: URL) {
        let folder = Self.folder(in: packageURL)
        let bytes = records.reduce(0) { $0 + (sizes[$1.file] ?? 0) }
        if bytesOnDisk != bytes { bytesOnDisk = bytes }
        var index = ViewerCopyIndex()
        for record in records where sizes[record.file] != nil {
            index.copies[original(record.original), default: []].append(
                .init(range: record.range, url: folder.appending(path: record.file), offset: record.offset)
            )
        }
        setIndex(index)
    }

    private func setIndex(_ index: ViewerCopyIndex) {
        guard index != self.index else { return }
        self.index = index
        version += 1
        onIndexChanged?()
    }

    /// The wanted stretches no kept copy holds, worked out as either
    /// changes and kept as `unmade`, which is what to read: the render
    /// worker asks four times a second.
    private var missing: [Wanted] {
        let held = Dictionary(grouping: records, by: { $0.original }).mapValues { $0.map(\.range) }
        return wanted.filter { want in
            !(held[want.original.path] ?? []).contains { $0.containsTimeRange(want.range) }
        }
    }

    /// The viewer is covered for want of the copy holding `time` of
    /// `original`: it is made next, before those of clips ahead of it, which
    /// in a long edit just opened took minutes (F197 in
    /// docs/code-review-notes.md). The one being made is finished first.
    func showing(_ original: URL, at time: CMTime) {
        shown = (original.standardizedFileURL, time)
    }

    /// The copy to make next: the one shown, else the first.
    private var next: Wanted? {
        guard let shown else { return unmade.first }
        return unmade.first { $0.original == shown.original && $0.range.containsTime(shown.time) } ?? unmade.first
    }

    private func startIfNeeded() {
        guard job == nil, !isPlaying || urgent > 0, isOwner, let package = packageURL, let next else { return }
        let folder = Self.folder(in: package)
        let name = "\(UUID().uuidString).mov"
        progressNote = (next.name, 0)
        making = next
        let freeSpace = freeSpace
        let hold = hold
        // Background work, as renders and analysis are: started from the
        // main actor it took the main thread's priority.
        job = Task(priority: .utility) { [weak self] in
            let made: Record?
            var whole: Int64?
            do {
                guard let stamp = FileStamp(url: next.original) else { throw CancellationError() }
                try ProjectStore.makeFolder(folder, inPackage: package)
                let destination = folder.appending(path: name)
                let offset = try await Self.copy(
                    next.original, range: next.range, to: destination,
                    hasRoom: { (freeSpace(folder) ?? .max) > CacheSpace.reserve },
                    isHeld: { hold.withLock { $0 } }
                ) { fraction in
                    Task { @MainActor in
                        self?.progressNote?.progress = fraction
                        self?.onProgress?(fraction)
                    }
                }
                let timescale = max(next.range.start.timescale, next.range.end.timescale, 600)
                made = Record(
                    file: name, original: next.original.path, stamp: stamp,
                    start: next.range.start.seconds, end: next.range.end.seconds, timescale: timescale,
                    offsetValue: offset.value, offsetTimescale: offset.timescale,
                    startValue: next.range.start.value, startTimescale: next.range.start.timescale,
                    endValue: next.range.end.value, endTimescale: next.range.end.timescale
                )
            } catch {
                if let short = error as? OutOfRoom {
                    whole = short.wholeBytes
                } else if !(error is CancellationError) {
                    NSLog("Couldn't copy a clip to ProRes: %@", ErrorAdvice.chain(of: error))
                }
                try? FileManager.default.removeItem(at: folder.appending(path: name))
                made = nil
            }
            guard let self else { return }
            self.job = nil
            self.making = nil
            self.progressNote = nil
            if let made, self.packageURL == package {
                self.keep(made, of: next.original, in: package)
            } else if made == nil, !Task.isCancelled {
                // A file that can't be copied isn't tried again until the
                // project changes what it uses, and one there was no room
                // for not until there is.
                if let whole {
                    self.tooLarge.removeAll { $0.want == next }
                    self.tooLarge.append((next, whole))
                    self.isShortOfSpace = true
                }
                self.wanted.removeAll { $0 == next }
                self.startIfNeeded()
            } else {
                // Stopped for a change of what is wanted (not for play,
                // which `startIfNeeded` waits out): go on with the rest.
                self.startIfNeeded()
            }
        }
    }

    // MARK: What is wanted

    /// The browser clips the timelines' clips use any of, each as a stretch
    /// of its file, in the order the clips come: every scene a clip's trim
    /// overlaps, whole, or the whole file for an asset whose scenes aren't
    /// known yet (`sceneTracks` has no scores for it). Footage that is
    /// already ProRes is read as it is. Each scene is a stretch of its own,
    /// so placing the scene beside one already copied doesn't copy both
    /// again. A whole video with no detected scenes (none found yet, or
    /// detection off) longer than `wholeCopyLimit` is marked
    /// `needsAgreement`.
    nonisolated static func stretches(in project: EditingProject, sceneTracks: [UUID: ChangeScoreTrack] = [:]) -> [Wanted] {
        var wanted: [Wanted] = []
        var seen: Set<String> = []
        var scenesOf: [UUID: [SceneRange]] = [:]
        // Standardizing a path asks the file system, so once a file, not
        // for each of its clips (F208 in docs/code-review-notes.md).
        var originals: [URL: URL] = [:]
        for timeline in project.timelines {
            for layer in timeline.layers {
                for clip in layer.clips where clip.streams != .audio {
                    guard case .media(let assetID) = clip.source, let asset = project.mediaClip(id: assetID),
                          // An animated picture is read through a ProRes movie.
                          asset.kind == .video, !asset.isAnimatedPicture, let url = asset.url, needsCopy(codec: asset.codecName)
                    else { continue }
                    let usedStart = clip.playedRange.start, usedEnd = clip.playedRange.end
                    let scenes: [SceneRange]
                    if let known = scenesOf[assetID] {
                        scenes = known
                    } else {
                        scenes = project.scenes(ofAsset: assetID, track: sceneTracks[assetID])
                        scenesOf[assetID] = scenes
                    }
                    let original = originals[url] ?? url.standardizedFileURL
                    originals[url] = original
                    // In the asset's own time, as trims and scenes are.
                    var spans = scenes.filter { $0.start < usedEnd && $0.end > usedStart }.map { ($0.start, $0.end) }
                    if spans.isEmpty { spans = [(usedStart, usedEnd)] }
                    // Cuts found by detection, rather than only by hand.
                    let detected = !asset.skipsSceneDetection && sceneTracks[assetID] != nil
                    for (start, end) in spans {
                        let range = CMTimeRange(
                            start: CMTimeMaximum(.zero, asset.fileTime(forSourceTime: start)),
                            end: CMTimeMinimum(asset.duration, asset.fileTime(forSourceTime: end))
                        )
                        guard range.duration > .zero else { continue }
                        let key = "\(original.path) \(range.start.value)/\(range.start.timescale) \(range.end.value)/\(range.end.timescale)"
                        guard seen.insert(key).inserted else { continue }
                        wanted.append(Wanted(
                            original: original, name: asset.name, range: range, assetID: assetID,
                            needsAgreement: !detected && range.duration.seconds > wholeCopyLimit
                        ))
                    }
                }
            }
        }
        return wanted
    }

    /// The parts of `whole`, a long video's whole copy not agreed to, that
    /// the project's clips play, each with `partMargin` either side for
    /// transitions and small trims, and out to whole multiples of
    /// `partStep`, so that nudging a trim doesn't copy it again. One inside
    /// another is left out.
    nonisolated static func playedParts(of whole: Wanted, in project: EditingProject) -> [Wanted] {
        guard let asset = project.mediaClip(id: whole.assetID) else { return [] }
        var ranges: [CMTimeRange] = []
        for clip in project.timelines.flatMap(\.layers).flatMap(\.clips)
        where clip.streams != .audio && clip.source == .media(whole.assetID) {
            let start = asset.fileTime(forSourceTime: clip.playedRange.start).seconds - partMargin
            let end = asset.fileTime(forSourceTime: clip.playedRange.end).seconds + partMargin
            guard start.isFinite, end.isFinite else { continue }
            let part = CMTimeRange(
                start: CMTime(seconds: (start / partStep).rounded(.down) * partStep, preferredTimescale: 600),
                end: CMTime(seconds: (end / partStep).rounded(.up) * partStep, preferredTimescale: 600)
            ).intersection(whole.range)
            if part.duration > .zero, !ranges.contains(where: { $0.containsTimeRange(part) }) {
                ranges.removeAll { part.containsTimeRange($0) }
                ranges.append(part)
            }
        }
        return ranges.map { Wanted(original: whole.original, name: whole.name, range: $0, assetID: whole.assetID) }
    }

    /// Seconds copied either side of what a clip plays of a long video.
    nonisolated static let partMargin: Double = 5
    /// What such a part's ends are rounded out to, in seconds.
    nonisolated static let partStep: Double = 10

    /// Whether footage in `codec` is copied: all but ProRes, which already
    /// decodes frame by frame and is what a copy would be.
    nonisolated static func needsCopy(codec: String) -> Bool {
        !codec.hasPrefix("ProRes")
    }

    // MARK: Copying

    /// Copies `range` of `original`'s picture to `destination`, ProRes at
    /// the original's size and frame times less the first frame's, which
    /// it returns, then reads the copy back and throws unless its frames,
    /// plus that, are at the times written. Throws `OutOfRoom` once
    /// `hasRoom`, asked as it starts and every second or so of footage,
    /// says no. Waits between frames while `isHeld`.
    @discardableResult
    nonisolated static func copy(
        _ original: URL, range: CMTimeRange, to destination: URL, hasRoom: @Sendable () -> Bool = { true },
        isHeld: @Sendable () -> Bool = { false },
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> CMTime {
        guard hasRoom() else { throw OutOfRoom(wholeBytes: 1) }
        let asset = MediaFile.asset(at: original)
        guard let track = try await asset.loadTracks(withMediaType: .video).first,
              let format = try await track.load(.formatDescriptions).first
        else { throw CancellationError() }
        // Stored at the original's stored size, with its pixels' shape,
        // so the copy's frames are the pixels the original's drawing is
        // set up for (`MediaTrackInfo.orientedTransform`); written at
        // `naturalSize`, footage with pixels that aren't square was
        // copied stretched and then stretched again (F155).
        let shape = PixelShape(format)
        let natural = if let shape { shape.stored } else { try await track.load(.naturalSize) }
        let transform = try await track.load(.preferredTransform)
        let deep = isDeep(format)
        // Footage with transparency keeps it, in ProRes 4444.
        let alpha = hasAlpha(format)
        let pixels = alpha ? kCVPixelFormatType_4444AYpCbCr16
            : deep ? kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: pixels,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        reader.timeRange = range
        try? FileManager.default.removeItem(at: destination)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .mov)
        var settings: [String: Any] = [
            AVVideoCodecKey: alpha ? AVVideoCodecType.proRes4444 : deep ? AVVideoCodecType.proRes422HQ : AVVideoCodecType.proRes422,
            AVVideoWidthKey: Int(natural.width),
            AVVideoHeightKey: Int(natural.height),
        ]
        if let colors = colorProperties(of: format) { settings[AVVideoColorPropertiesKey] = colors }
        if let ratio = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_PixelAspectRatio) as? [String: Any],
           shape != nil,
           let across = ratio[kCMFormatDescriptionKey_PixelAspectRatioHorizontalSpacing as String] as? Int,
           let down = ratio[kCMFormatDescriptionKey_PixelAspectRatioVerticalSpacing as String] as? Int {
            settings[AVVideoPixelAspectRatioKey] = [
                AVVideoPixelAspectRatioHorizontalSpacingKey: across, AVVideoPixelAspectRatioVerticalSpacingKey: down,
            ]
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        input.transform = transform
        // On the original's own timescale: on the writer's default, 600,
        // a Matroska file's reference movie's frame times (24,000,000ths)
        // came back moved by up to a tenth of a millisecond, the read-back
        // below failed, and no copy of the file was ever kept.
        let timescale = try await track.load(.naturalTimeScale)
        if timescale > 0 { input.mediaTimeScale = timescale }
        guard writer.canAdd(input) else { throw CancellationError() }
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else { throw reader.error ?? writer.error ?? CancellationError() }
        var written: [CMTime] = []
        let length = max(range.duration.seconds, 1e-6)
        // Used by one thread at a time: this waits while a frame is read.
        let frames = HandedOver(value: output)
        do {
            while let sample = try await nextSample(of: frames) {
                try Task.checkCancellation()
                while !input.isReadyForMoreMediaData {
                    try await Task.sleep(for: .milliseconds(2))
                }
                let time = CMSampleBufferGetPresentationTimeStamp(sample)
                if written.isEmpty { writer.startSession(atSourceTime: time) }
                guard input.append(sample) else { throw writer.error ?? CancellationError() }
                written.append(time)
                if written.count.isMultiple(of: Self.framesBetweenSpaceChecks), !hasRoom() {
                    // About what it would take whole, from what it has so far.
                    let bytes = Double((try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int) ?? 0)
                    let done = min(1, max(0.001, (time.seconds - range.start.seconds) / length))
                    throw OutOfRoom(wholeBytes: max(1, Int64(bytes / done)))
                }
                progress(min(1, (time.seconds - range.start.seconds) / length))
                while isHeld() {
                    try Task.checkCancellation()
                    try await Task.sleep(for: .milliseconds(50))
                }
            }
            guard reader.status == .completed, !written.isEmpty else { throw reader.error ?? CancellationError() }
        } catch {
            reader.cancelReading()
            writer.cancelWriting()
            throw error
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CancellationError() }
        // Read back: every frame where it was written, its first at 0.
        let offset = written.min() ?? .zero
        let copied = try await frameTimes(of: destination)
        guard copied.count == written.count,
              zip(copied, written.sorted()).allSatisfy({ abs(CMTimeAdd($0, offset).seconds - $1.seconds) < 1e-6 })
        else { throw CancellationError() }
        return offset
    }

    /// A copy stopped to leave the disk its reserve (`CacheSpace`), and
    /// about how many bytes it would take whole.
    struct OutOfRoom: Error {
        var wholeBytes: Int64
    }

    /// A 4K frame of 422 HQ is under 5 MB, so far less than the reserve is
    /// written between two checks.
    nonisolated private static let framesBetweenSpaceChecks = 24

    /// The presentation times of the frames of `url`'s picture, in order.
    nonisolated static func frameTimes(of url: URL) async throws -> [CMTime] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CancellationError() }
        let reading = HandedOver(value: (reader, output))
        return try await SampleReading.run { isCancelled in
            var times: [CMTime] = []
            while let sample = reading.value.1.copyNextSampleBuffer() {
                if isCancelled() { throw CancellationError() }
                guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
                times.append(CMSampleBufferGetPresentationTimeStamp(sample))
            }
            return times.sorted()
        }
    }

    /// The next frame of `output`, read away from Swift's cooperative pool:
    /// copies reading on it, enough at once to hold every thread, stalled
    /// every read in the process for good (F236 in
    /// docs/code-review-notes.md).
    nonisolated private static func nextSample(of output: HandedOver<AVAssetReaderTrackOutput>) async throws -> CMSampleBuffer? {
        try await SampleReading.run { _ in HandedOver(value: output.value.copyNextSampleBuffer()) }.value
    }

    /// Whether the footage is deeper than 8 bits or HDR, for 422 HQ.
    nonisolated private static func isDeep(_ format: CMFormatDescription) -> Bool {
        let depth = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int
        if let depth, depth > 8 { return true }
        let transfer = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
        return transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String)
            || transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
    }

    /// Whether the footage says it has transparency (HEVC with alpha, or
    /// any format tagged so).
    nonisolated private static func hasAlpha(_ format: CMFormatDescription) -> Bool {
        CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_ContainsAlphaChannel) as? Bool == true
    }

    /// The footage's color tags, carried over to the copy.
    nonisolated private static func colorProperties(of format: CMFormatDescription) -> [String: String]? {
        func tag(_ key: CFString) -> String? { CMFormatDescriptionGetExtension(format, extensionKey: key) as? String }
        guard let primaries = tag(kCMFormatDescriptionExtension_ColorPrimaries),
              let transfer = tag(kCMFormatDescriptionExtension_TransferFunction),
              let matrix = tag(kCMFormatDescriptionExtension_YCbCrMatrix)
        else { return nil }
        return [
            AVVideoColorPrimariesKey: primaries,
            AVVideoTransferFunctionKey: transfer,
            AVVideoYCbCrMatrixKey: matrix,
        ]
    }

    // MARK: Where they are kept

    nonisolated static func folder(in packageURL: URL) -> URL {
        packageURL.appending(path: "Cache/ViewerCopies", directoryHint: .isDirectory)
    }

    nonisolated private static func indexFile(in packageURL: URL) -> URL {
        folder(in: packageURL).appending(path: "index.json")
    }

    nonisolated private static func readRecords(in packageURL: URL) -> [Record] {
        guard let data = try? Data(contentsOf: indexFile(in: packageURL)) else { return [] }
        // The index is a file in the package anyone can edit, and a copy
        // it names is deleted once unused: a record whose file was
        // "../../.." deleted the folder the project is in, and one whose
        // times didn't fit a CMTime trapped. Only plain names of files in
        // the folder, with times that fit, are taken; the rest are
        // forgotten, as a cache can be.
        let records = (try? JSONDecoder().decode([Record].self, from: data)) ?? []
        return records.filter(\.isSound)
    }

    nonisolated private static func writeRecords(_ records: [Record], in packageURL: URL) {
        let folder = folder(in: packageURL)
        try? ProjectStore.makeFolder(folder, inPackage: packageURL)
        if let data = try? JSONEncoder().encode(records) { try? data.write(to: indexFile(in: packageURL), options: .atomic) }
    }
}
