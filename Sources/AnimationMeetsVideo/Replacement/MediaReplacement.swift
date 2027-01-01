import CoreMedia
import Foundation

extension EditingProject {
    /// The parts of an asset's original time that clips in any timeline use.
    func usedRanges(ofMedia assetID: UUID) -> [CMTimeRange] {
        var ranges: [CMTimeRange] = []
        let media = mediaClip(id: assetID)
        for timeline in timelines {
            for layer in timeline.layers {
                for clip in layer.clips where clip.source == .media(assetID) {
                    guard let range = media.map({ clip.usedRange(of: $0) }) ?? CMTimeRange(start: clip.trimStart, end: clip.trimEnd) else { continue }
                    if range.isValid, range.duration > .zero { ranges.append(range) }
                }
            }
        }
        return ranges + usedInputRanges(ofMedia: assetID)
    }

    /// `usedRanges`, and the footage past clips' trims that transitions at
    /// their cuts play: what a replacement file has to have (F78).
    func neededRanges(ofMedia assetID: UUID) -> [CMTimeRange] {
        guard let media = mediaClip(id: assetID) else { return [] }
        var ranges = usedRanges(ofMedia: assetID)
        // How far the footage goes now: a joint plays nothing past it.
        let footage = CMTimeRange(start: CMTimeMaximum(.zero, CMTimeSubtract(.zero, media.alignmentOffset)), end: media.sourceEnd)
        func need(_ clip: TimelineClip, beforeStart: Bool, for length: CMTime) {
            guard clip.source == .media(assetID), length > .zero else { return }
            let span = clip.sourceSpan(length, beforeStart: beforeStart)
            let range = beforeStart != clip.isReversed
                ? CMTimeRange(start: CMTimeSubtract(clip.trimStart, span), end: clip.trimStart)
                : CMTimeRange(start: clip.trimEnd, duration: span)
            // Looped, what is past its trims is the loop again.
            let played = (clip.loop?.fold.used(from: range.start, to: range.end) ?? range).intersection(footage)
            if played.isValid, played.duration > .zero { ranges.append(played) }
        }
        for timeline in timelines {
            for layer in timeline.layers {
                for clip in layer.clips {
                    guard let transition = clip.transitionIn, let lead = joinedLead(of: clip, among: layer.clips),
                          let previous = predecessor(joining: clip, among: layer.clips)
                    else { continue }
                    need(clip, beforeStart: true, for: lead)
                    need(previous, beforeStart: false, for: CMTimeSubtract(transition.duration, lead))
                }
            }
        }
        return ranges
    }

    /// Points an asset at a different file. Clips, scenes and trims refer to
    /// the asset, so nothing else changes; `offset` says where original time
    /// falls in the new file. The old path is remembered, but no file is
    /// copied or deleted.
    mutating func replaceMedia(id assetID: UUID, with replacement: MediaClip, offset: CMTime) {
        guard let index = clips.firstIndex(id: assetID), let newURL = replacement.url else { return }
        // The first replacement keeps how long the original was; later ones
        // must not mistake an earlier replacement's length for it.
        if clips[index].originalDuration == nil, !clips[index].wasReplaced {
            clips[index].originalDuration = clips[index].duration
        }
        if let oldURL = clips[index].url, oldURL.path != newURL.path {
            let old = oldURL.path
            clips[index].previousPaths.removeAll { $0 == old }
            clips[index].previousPaths.append(old)
            // Another picture isn't the frame that was frozen.
            clips[index].frozenFrom = nil
            clips[index].isFreezeFrame = false
        }
        // Pointing back at an earlier file takes it off the list of earlier files.
        clips[index].previousPaths.removeAll { $0 == newURL.path }

        clips[index].url = newURL
        clips[index].kind = replacement.kind
        clips[index].duration = replacement.duration
        clips[index].frameRate = replacement.frameRate
        clips[index].colorSpace = replacement.colorSpace
        clips[index].codecName = replacement.codecName
        clips[index].hasAudio = replacement.hasAudio
        clips[index].acceptedStamp = replacement.acceptedStamp
        clips[index].alignmentOffset = offset
    }

    /// Records that the original was forgotten. The reference data itself is
    /// deleted when the project is next saved, so this can be undone until then.
    mutating func markReferenceForgotten(forAsset assetID: UUID) {
        guard let index = clips.firstIndex(id: assetID) else { return }
        clips[index].referenceForgotten = true
    }

    /// Changes only the alignment, for when the person re-syncs the file
    /// already in place.
    mutating func setAlignmentOffset(_ offset: CMTime, forAsset assetID: UUID) {
        guard let index = clips.firstIndex(id: assetID) else { return }
        clips[index].alignmentOffset = offset
    }
}

/// Matches files in a folder to assets by name, for replacing many at once.
enum BulkReplacementMatcher {
    struct Match: Equatable {
        var assetID: UUID
        var url: URL
    }

    /// For each asset, the file in `candidates` with its name: the current
    /// file name or the original's, ignoring case. When none matches exactly,
    /// a single file with the same name apart from the extension is accepted,
    /// since a stand-in is often a different container. A name that more than
    /// one file could match is left out rather than guessed.
    static func matches(
        for assets: [(id: UUID, fileNames: [String])],
        among candidates: [URL]
    ) -> [Match] {
        var byName: [String: [URL]] = [:]
        var byBase: [String: [URL]] = [:]
        for url in candidates {
            byName[url.lastPathComponent.lowercased(), default: []].append(url)
            byBase[url.deletingPathExtension().lastPathComponent.lowercased(), default: []].append(url)
        }

        var matches: [Match] = []
        var claimed: Set<URL> = []
        for asset in assets {
            var found: URL?
            var ambiguous = false
            for name in asset.fileNames {
                let exact = byName[name.lowercased()] ?? []
                if exact.count == 1 { found = exact[0]; break }
                if exact.count > 1 { ambiguous = true; break }
            }
            if found == nil, !ambiguous {
                for name in asset.fileNames {
                    let base = (name as NSString).deletingPathExtension.lowercased()
                    let similar = byBase[base] ?? []
                    if similar.count == 1 { found = similar[0]; break }
                    if similar.count > 1 { break }
                }
            }
            if let found, claimed.insert(found).inserted {
                matches.append(Match(assetID: asset.id, url: found))
            }
        }
        return matches
    }
}
