import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import os

/// The matte wipe maps one composition was built with, by asset ID, and the
/// footage its transitions' lines are filled with: its
/// instructions draw with these, whatever a later build loads.
/// CIImage is immutable, so it is shared across the compositor's queues.
struct MatteMapSet: @unchecked Sendable {
    var images: [UUID: CIImage] = [:]
    /// What each was loaded from, for the render key.
    var stamps: [UUID: String] = [:]
    var footage: [FillFootage: Footage] = [:]

    /// Frames of a video, `rate` a second.
    struct Footage {
        var rate: Double
        var frames: [CIImage]

        /// The one showing `seconds` in; the last from its end on.
        func frame(at seconds: Double) -> CIImage? {
            frames.isEmpty ? nil : frames[Int(seconds * rate + 0.01).clamped(between: 0, and: frames.count - 1)]
        }
    }
}

/// Loads the frames matte wipes read their map from while a composition
/// is built: `LayeredCompositor` draws each frame synchronously and can't
/// wait for a file. A map is the first frame of a video in the project.
/// This is a cache of the latest version read of each map, so a build
/// doesn't decode a file again; each build keeps its own `MatteMapSet`,
/// so a later build reading another version doesn't change what an
/// earlier composition draws.
final class MatteMaps: @unchecked Sendable {
    static let shared = MatteMaps()

    private struct Entry {
        var stamp: String
        var image: CIImage
    }

    private let entries = OSAllocatedUnfairLock<[UUID: Entry]>(uncheckedState: [:])

    /// Footage read, with how many seconds of it were asked for: the last
    /// few, since a start tried in the inspector is seldom gone back to.
    private struct FootageEntry {
        var source: FillFootage
        var stamp: String
        var seconds: Double
        var footage: MatteMapSet.Footage
    }

    private let footage = OSAllocatedUnfairLock<[FootageEntry]>(uncheckedState: [])
    private static let footageKept = 12
    /// The most footage read for one transition; a longer one holds its
    /// last frame.
    static let longestFootage = 20.0
    /// The longer side footage is read at. It shows through thin lines that
    /// rush by, and every frame of it is kept.
    static let footageSize = 1280.0

    /// The map of every video a matte wipe in `project` reads, decoding
    /// those not cached yet or whose file has changed. One that can't be
    /// read is left out: its wipes use noise in the viewer, and an export
    /// stops (`CompositionError.unreadableMatte`).
    func load(for project: EditingProject) async -> MatteMapSet {
        var wanted: Set<UUID> = []
        var filling: [FillFootage: Double] = [:]
        for timeline in project.timelines {
            for layer in timeline.layers {
                for clip in layer.clips {
                    for (_, transition) in clip.transitions {
                        if let source = transition.fillFootage {
                            filling[source] = max(filling[source] ?? 0, min(transition.duration.seconds, Self.longestFootage))
                        } else if let id = transition.matteAsset {
                            wanted.insert(id)
                        }
                    }
                }
            }
        }
        var loaded = MatteMapSet()
        for (source, seconds) in filling {
            guard let clip = project.clips.first(id: source.asset), let url = clip.url else { continue }
            let stamp = Self.stamp(of: url)
            let kept = footage.withLockUnchecked { entries in
                entries.first { $0.source == source && $0.stamp == stamp && $0.seconds >= seconds - 0.0001 }?.footage
            }
            guard let read = if let kept { kept } else { await Self.read(source, of: clip, at: url, seconds: seconds) } else { continue }
            if kept == nil {
                footage.withLockUnchecked { entries in
                    entries.removeAll { $0.source == source }
                    entries.append(FootageEntry(source: source, stamp: stamp, seconds: seconds, footage: read))
                    if entries.count > Self.footageKept { entries.removeFirst(entries.count - Self.footageKept) }
                }
            }
            loaded.footage[source] = read
            loaded.images[source.asset] = read.frames.first
            loaded.stamps[source.asset] = stamp
        }
        for id in wanted {
            guard let url = project.clips.first(id: id)?.url else { continue }
            let stamp = Self.stamp(of: url)
            if let kept = entries.withLockUnchecked({ $0[id] }), kept.stamp == stamp {
                loaded.images[id] = kept.image
                loaded.stamps[id] = stamp
                continue
            }
            let generator = AVAssetImageGenerator(asset: MediaFile.asset(at: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1920, height: 1920)
            generator.requestedTimeToleranceAfter = .positiveInfinity
            guard let frame = try? await generator.image(at: .zero).image else { continue }
            let image = CIImage(cgImage: frame, options: [.colorSpace: NSNull()])
            entries.withLockUnchecked { $0[id] = Entry(stamp: stamp, image: image) }
            loaded.images[id] = image
            loaded.stamps[id] = stamp
        }
        return loaded
    }

    private static func stamp(of url: URL) -> String {
        FileStamp(url: url).map { "\(url.path) \($0.byteCount) \($0.modified ?? 0)" } ?? url.path
    }

    /// `seconds` of `clip` from where `source` starts, at its own rate, nil
    /// when none can be read. Kept as JPEG, a twentieth of the size of the
    /// pictures, which Core Image reads as each is drawn.
    private static func read(_ source: FillFootage, of clip: MediaClip, at url: URL, seconds: Double) async -> MatteMapSet.Footage? {
        let rate = clip.frameRate > 0 ? min(clip.frameRate, 60) : 24
        let last = max(0, clip.duration.seconds - 1 / rate)
        let start = min(source.start, last)
        let count = max(1, Int((min(seconds, last - start) * rate).rounded(.up)) + 1)
        // Into each frame, clear of where it begins.
        let times = (0..<count).map { CMTime(seconds: min(start + (Double($0) + 0.25) / rate, last + 0.25 / rate), preferredTimescale: 600_000) }
        let generator = AVAssetImageGenerator(asset: MediaFile.asset(at: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: footageSize, height: footageSize)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var frames: [Double: CIImage] = [:]
        for await result in generator.images(for: times) {
            guard case .success(let requested, let picture, _) = result, let image = compressed(picture) else { continue }
            frames[requested.seconds] = image
        }
        // One that can't be read leaves the one before it showing.
        var shown: CIImage?
        let all = times.compactMap { time -> CIImage? in
            shown = frames[time.seconds] ?? shown
            return shown
        }
        return all.isEmpty ? nil : MatteMapSet.Footage(rate: rate, frames: all)
    }

    private static func compressed(_ picture: CGImage) -> CIImage? {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(writer, picture, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { return nil }
        return CIImage(data: data as Data, options: [.colorSpace: NSNull()])
    }
}
