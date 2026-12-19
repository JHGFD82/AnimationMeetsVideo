import Foundation

/// A movie standing in for an MP4 or QuickTime file that lists an open
/// GOP's keyframes as ones decoding can start at, as ffmpeg writes them.
/// Frames shown before such a keyframe follow it and refer to the pictures
/// before it, so AVFoundation, starting a read there, gives up with nothing
/// decoded (-11821 under -12137), or gives a wrong picture: in some H.264
/// files most frames couldn't be sought to, rendered or read
/// (code-review-notes.md, F210).
///
/// The movie is the file's own index (its `moov`), pointing at the file for
/// the samples, with those keyframes described as open in a sample group, as
/// Apple's encoders describe theirs. A read then starts at one only for what
/// is shown after it. Everything else the file says stands: its tracks,
/// edits, color and metadata. Taken off the list of keyframes instead, they
/// were right too, but many encodes have few others, and a seek decoded from
/// as far back as the start of the film. It takes about what the index does,
/// a few megabytes for a film.
enum OpenKeyframeMovie {
    enum Failure: Error { case notNeeded, malformed, tooLarge }

    /// Whether the file at `url` needs one. Reads its index, not its
    /// samples. False for a file that can't be read as a movie, and for a
    /// fragmented one, whose samples aren't in its index.
    static func isNeeded(for url: URL) -> Bool {
        guard let parts = try? parts(of: url) else { return false }
        return (try? rewritten(parts.index, pointingAt: url)) != nil
    }

    /// Writes the movie for the file at `url`; throws when it needs none.
    static func write(for url: URL, to destination: URL) throws {
        let parts = try parts(of: url)
        var movie = parts.type
        movie.append(box("moov", try rewritten(parts.index, pointingAt: url)))
        try movie.write(to: destination)
    }

    /// Describes the open keyframes of `movie`, a Matroska file's, in
    /// place. Matroska marks them keyframes like any other, and so does the
    /// movie as Core Media writes it. Nothing changes when it has none.
    static func describeKeyframes(of movie: URL) throws {
        let parts = try parts(of: movie)
        let index: Data
        do { index = try rewritten(parts.index, pointingAt: nil) } catch Failure.notNeeded { return }
        try (parts.type + box("moov", index)).write(to: movie)
    }

    // MARK: Boxes

    /// A box's type and where its contents are.
    private struct Box {
        var type: String
        var contents: Range<Int>
    }

    /// The longest index taken up: a day of video's is under this.
    private static let longestIndex = 512 << 20
    /// The most frames looked through: over three days at 60 a second.
    private static let mostSamples = 20_000_000

    /// The file's `ftyp` box whole, empty when it has none, and the
    /// contents of its `moov`.
    private static func parts(of url: URL) throws -> (type: Data, index: Data) {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let end = try file.seekToEnd()
        var type = Data(), offset: UInt64 = 0
        while offset + 8 <= end {
            try file.seek(toOffset: offset)
            guard let header = try file.read(upToCount: 16), header.count >= 8 else { throw Failure.malformed }
            var size = UInt64(number(header, at: 0)), headerSize: UInt64 = 8
            if size == 1 {
                guard header.count == 16 else { throw Failure.malformed }
                size = UInt64(number(header, at: 8)) << 32 | UInt64(number(header, at: 12))
                headerSize = 16
            } else if size == 0 {
                size = end - offset
            }
            guard size >= headerSize, size <= end - offset else { throw Failure.malformed }
            switch name(header, at: 4) {
            case "ftyp" where size <= 4_096:
                try file.seek(toOffset: offset)
                type = try file.read(upToCount: Int(size)) ?? Data()
            case "moov":
                guard size <= longestIndex else { throw Failure.tooLarge }
                try file.seek(toOffset: offset + headerSize)
                guard let index = try file.read(upToCount: Int(size - headerSize)), index.count == Int(size - headerSize) else {
                    throw Failure.malformed
                }
                return (type, index)
            default: break
            }
            offset += size
        }
        throw Failure.malformed
    }

    /// The boxes in `range` of `data`.
    private static func boxes(in data: Data, _ range: Range<Int>) throws -> [Box] {
        var found: [Box] = [], offset = range.lowerBound
        // QuickTime may end a list of boxes with four zero bytes.
        while offset + 8 <= range.upperBound {
            var size = Int(number(data, at: offset)), headerSize = 8
            if size == 1 {
                guard offset + 16 <= range.upperBound, number(data, at: offset + 8) == 0 else { throw Failure.malformed }
                size = Int(number(data, at: offset + 12))
                headerSize = 16
            } else if size == 0 {
                size = range.upperBound - offset
            }
            guard size >= headerSize, size <= range.upperBound - offset else { throw Failure.malformed }
            found.append(Box(type: name(data, at: offset + 4), contents: (offset + headerSize)..<(offset + size)))
            offset += size
        }
        return found
    }

    private static func number(_ data: Data, at offset: Int) -> UInt32 {
        let start = data.startIndex + offset
        return data[start..<(start + 4)].reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func name(_ data: Data, at offset: Int) -> String {
        let start = data.startIndex + offset
        return String(decoding: data[start..<(start + 4)], as: Unicode.ASCII.self)
    }

    private static func bytes(_ number: UInt32) -> Data {
        withUnsafeBytes(of: number.bigEndian) { Data($0) }
    }

    private static func box(_ type: String, _ contents: Data) -> Data {
        bytes(UInt32(contents.count + 8)) + Data(type.utf8) + contents
    }

    // MARK: Rewriting

    /// `index` with its open keyframes described, and its samples looked
    /// for in the file at `url`, or for nil, where they are already; throws
    /// when no track has one.
    private static func rewritten(_ index: Data, pointingAt url: URL?) throws -> Data {
        var found = false
        func rewrite(_ range: Range<Int>) throws -> Data {
            let inside = try boxes(in: index, range)
            let open = try openKeyframes(in: index, table: inside)
            if !open.isEmpty { found = true }
            var made = Data()
            for item in inside {
                switch item.type {
                case "trak", "mdia", "minf", "dinf", "stbl":
                    made.append(box(item.type, try rewrite(item.contents)))
                case "dref":
                    let references = try url.map { try references(index, item.contents, to: $0) }
                    made.append(box(item.type, references ?? index.subdata(in: item.contents)))
                default:
                    made.append(box(item.type, index.subdata(in: item.contents)))
                }
            }
            if !open.isEmpty { made.append(description(of: open)) }
            return made
        }
        let made = try rewrite(0..<index.count)
        guard found else { throw Failure.notNeeded }
        return made
    }

    /// The sample group (ISO 14496-15's `sync`) that says which keyframes are
    /// open: HEVC's type for such a picture, which AVFoundation heeds for
    /// H.264 too. `open` is in order, counted from 1.
    private static func description(of open: [UInt32]) -> Data {
        let cleanRandomAccess: UInt8 = 21
        let type = Data("sync".utf8)
        let kinds = bytes(1 << 24) + type + bytes(1) + bytes(1) + Data([cleanRandomAccess])
        // Runs of samples: those before an open keyframe in no group, then it.
        var runs = Data(), count: UInt32 = 0, last: UInt32 = 0
        for sample in open {
            for (length, group) in [(sample - last - 1, UInt32(0)), (1, 1)] where length > 0 {
                runs.append(bytes(length) + bytes(group))
                count += 1
            }
            last = sample
        }
        return box("sgpd", kinds) + box("sbgp", bytes(0) + type + bytes(count) + runs)
    }

    /// A track's data references, each to the file holding it, as ones to
    /// the file at `url`. A file whose samples are already elsewhere is
    /// left alone.
    private static func references(_ index: Data, _ range: Range<Int>, to url: URL) throws -> Data {
        guard range.count >= 8 else { throw Failure.malformed }
        let entries = try boxes(in: index, (range.lowerBound + 8)..<range.upperBound)
        let areInside = entries.allSatisfy { $0.contents.count >= 4 && number(index, at: $0.contents.lowerBound) & 1 == 1 }
        guard !entries.isEmpty, areInside else { throw Failure.notNeeded }
        let reference = box("url ", bytes(0) + Data(url.absoluteURL.absoluteString.utf8) + Data([0]))
        return entries.reduce(into: bytes(0) + bytes(UInt32(entries.count))) { made, _ in made.append(reference) }
    }

    /// The samples listed as keyframes, counted from 1.
    private static func keyframes(_ index: Data, _ range: Range<Int>) throws -> [UInt32] {
        try entries(index, range, size: 4).map { number(index, at: $0) }
    }

    /// Where each entry of a table begins: its count follows four bytes of
    /// version and flags, and the entries follow that.
    private static func entries(_ index: Data, _ range: Range<Int>, size: Int) throws -> StrideTo<Int> {
        guard range.count >= 8 else { throw Failure.malformed }
        let count = Int(number(index, at: range.lowerBound + 4)), start = range.lowerBound + 8
        guard count <= (range.upperBound - start) / size else { throw Failure.malformed }
        return stride(from: start, to: start + count * size, by: size)
    }

    /// The listed keyframes of a sample table, counted from 1, that a frame
    /// shown before them follows before the next one. None for a file that
    /// says what its keyframes are in a sample group, as Apple's encoders
    /// do for open HEVC: those are read rightly. Nor the first, with
    /// nothing before it to start from.
    private static func openKeyframes(in index: Data, table: [Box]) throws -> [UInt32] {
        func contents(_ type: String) -> Range<Int>? { table.first { $0.type == type }?.contents }
        guard let sync = contents("stss"), let offsets = contents("ctts"), let durations = contents("stts") else { return [] }
        let isDescribed = table.contains { item in
            item.type == "sgpd" && item.contents.count >= 8 && ["sync", "rap "].contains(name(index, at: item.contents.lowerBound + 4))
        }
        guard !isDescribed else { return [] }

        var keys = try keyframes(index, sync)[...]
        guard let first = keys.first else { return [] }
        var open: [UInt32] = []
        var key: (sample: UInt32, shown: Int64)?
        var runs = try entries(index, durations, size: 8).makeIterator()
        var duration: Int64 = 0, left: UInt32 = 0
        var sample: UInt32 = 0, decoded: Int64 = 0
        for entry in try entries(index, offsets, size: 8) {
            // Signed in practice whatever the table's version says.
            let offset = Int64(Int32(bitPattern: number(index, at: entry + 4)))
            for _ in 0..<number(index, at: entry) {
                sample += 1
                guard sample <= mostSamples else { throw Failure.tooLarge }
                while left == 0 {
                    guard let run = runs.next() else { throw Failure.malformed }
                    left = number(index, at: run)
                    duration = Int64(number(index, at: run + 4))
                }
                let shown = decoded + offset
                if keys.first == sample {
                    keys.removeFirst()
                    key = (sample, shown)
                } else if let current = key, shown < current.shown {
                    if current.sample != first { open.append(current.sample) }
                    key = nil
                }
                decoded += duration
                left -= 1
            }
        }
        return open
    }
}
