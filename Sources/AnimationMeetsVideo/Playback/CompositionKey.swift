import CoreMedia
import SwiftUI

/// Everything that affects the rendered composition. Layer renames, section
/// names, timeline names and markers are stripped so they don't swap the player item and
/// interrupt playback; a replaced file or a new alignment is included so
/// they do.
struct CompositionKey: Equatable {
    struct Media: Equatable {
        var id: UUID
        var path: String?
        var offset: CMTime
        var stamp: FileStamp?
    }

    var timelines: [Timeline]
    var media: [Media]
    /// The crossfade shape of joined cuts whose transitions don't choose
    /// one: it is in the fades the tracks are built with.
    var jointAudioCrossfade: AudioCrossfade
    /// The person's packages whose looks the clips use, as ID and content
    /// hash, so a package changed while the app runs builds the picture
    /// again with its new kernel.
    var packages: [String] = []
    /// The patterns that are still, which have no end: a keyframe set in
    /// one gives it an end, for its clips to loop at.
    var stillPatterns: [UUID] = []

    /// A section as far as playback goes, which is where it lies: it can
    /// lengthen the timeline.
    private static func placed(_ section: TimelineSection) -> TimelineSection {
        TimelineSection(id: section.id, name: "", start: section.start, end: section.end)
    }

    init(project: EditingProject) {
        jointAudioCrossfade = project.jointAudioCrossfade
        // A Waveform draws the sound as its timeline was built: with one
        // in the project, a volume or EQ edit builds it again, so the
        // waveform follows (docs/waveform-effect.md, "What it listens to").
        let hearsSound = project.timelines.contains { timeline in
            timeline.layers.contains { layer in layer.clips.contains { clip in clip.effects.contains { $0.kind == .waveform } } }
        }
        timelines = project.timelines.map { marked in
            let timeline = marked.withoutMarkers()
            guard !hearsSound else {
                var copy = timeline
                copy.name = ""
                for index in copy.layers.indices { copy.layers[index].customName = nil }
                copy.sections = copy.sections.map(Self.placed)
                return copy
            }
            var copy = timeline
            copy.name = ""
            for index in copy.layers.indices {
                copy.layers[index].customName = nil
                // Volume, pan and sound effects' settings are applied as
                // the sound plays (`AudioLevelTap`), without rebuilding the
                // player (every clip's sound is on a track of its own, so a
                // clip's volume crossing 0 dB changes nothing). What counts
                // is whether a pan is off center, which plays mono sound
                // from a stereo copy, and which effects its tap runs: the
                // player has to be rebuilt for those.
                func panned(_ pan: AnimatedValue<Double>) -> AnimatedValue<Double> {
                    AnimatedValue(pan == AnimatedValue(0.0) ? 0.0 : 1.0)
                }
                copy.layers[index].volume = AnimatedValue(0.0)
                copy.layers[index].pan = panned(copy.layers[index].pan)
                copy.layers[index].audioEffects = copy.layers[index].viewerAudioEffects
                    .map { Effect(id: $0.id, kind: $0.kind, controls: []) }
                for clip in copy.layers[index].clips.indices {
                    copy.layers[index].clips[clip].volume = AnimatedValue(0.0)
                    copy.layers[index].clips[clip].pan = panned(copy.layers[index].clips[clip].pan)
                    copy.layers[index].clips[clip].audioEffects = copy.layers[index].clips[clip].audioEffects
                        .filter(\.enabled).map { Effect(id: $0.id, kind: $0.kind, controls: []) }
                }
            }
            copy.sections = copy.sections.map(Self.placed)
            return copy
        }
        media = project.clips.map {
            Media(id: $0.id, path: $0.url?.path, offset: $0.alignmentOffset, stamp: $0.acceptedStamp)
        }
        // Only the person's packages, whose IDs have a dot, change as the
        // app runs.
        let registry = EffectRegistry.current
        var used = Set<String>()
        for timeline in project.timelines {
            for layer in timeline.layers {
                for clip in layer.clips {
                    for effect in clip.effects where effect.kind.rawValue.contains(".") {
                        if let package = registry.effect(named: effect.kind.rawValue)?.package { used.insert(package.id + "#" + package.renderIdentity) }
                    }
                }
            }
        }
        packages = used.sorted()
        stillPatterns = project.timelines.filter { $0.isPattern && project.isStill($0) }.map(\.id)
    }
}

extension CompositionKey {
    /// Whether the only difference from `old` is clips' speed (and the
    /// clips after them moving to follow it). What speed changes is which
    /// frames play when, which only playing shows, so a drag of it doesn't
    /// need the picture updated as it goes.
    func differsOnlyInSpeed(from old: CompositionKey) -> Bool {
        guard timelines.count == old.timelines.count, media == old.media, jointAudioCrossfade == old.jointAudioCrossfade,
              packages == old.packages, stillPatterns == old.stillPatterns
        else { return false }
        func neutral(_ timelines: [Timeline]) -> [Timeline] {
            timelines.map { timeline in
                var copy = timeline
                for layer in copy.layers.indices {
                    for clip in copy.layers[layer].clips.indices {
                        copy.layers[layer].clips[clip].time.speed = AnimatedValue(100.0)
                        copy.layers[layer].clips[clip].startOffset = .zero
                    }
                }
                return copy
            }
        }
        return neutral(timelines) == neutral(old.timelines)
    }
}

/// What the viewer's player item has to be built again for: the
/// composition (`CompositionKey`) without what the compositor takes as each
/// frame is drawn (`LiveValues`), which is every clip's effects' values and
/// anchor point. Two projects with the same key play the same item, the
/// values patched in; one that differs (a clip added, moved, trimmed or
/// retimed, a transition, the layers' order, a replaced file, an effect
/// added, removed or turned off, a pan moved off center) is built again.
/// Transform effects are left out altogether: the compositor folds them
/// from the patched values, so adding one (as a drag in the viewer does)
/// doesn't build the item again.
/// A Text effect's words and font are left out too: the compositor lays
/// text out as it draws, so typing or picking a font is drawn at once.
/// (`EditingProject.structure` keeps them, since they name the clip.)
struct StructureKey: Equatable {
    private var composition: CompositionKey

    init(project: EditingProject) {
        self.init(composition: CompositionKey(project: project))
    }

    init(composition key: CompositionKey) {
        composition = key
        for t in composition.timelines.indices {
            if var cell = composition.timelines[t].pattern?.cell {
                // The compositor sizes a cell that follows its art as it
                // draws, so whether it does is a value.
                cell.changeControl(.cellFollowsArt) { $0.choice = OnOff.off.rawValue }
                // It gives the instances their colorings then too.
                cell.changeControl(.colorings) { $0.choice = ColoringCount.one.rawValue }
                composition.timelines[t].pattern?.cell = .bare(cell)
                // And ripples them then, however many there are
                // (`DrawClip.withValues` takes the whole list). Whether they
                // leave the pattern still is in `stillPatterns`.
                composition.timelines[t].pattern?.ripples = []
            }
            for l in composition.timelines[t].layers.indices {
                for c in composition.timelines[t].layers[l].clips.indices {
                    // Transform effects have no input, track or pass of
                    // their own: the compositor folds them as it draws, so
                    // one added, removed or switched off is a value too, and
                    // a viewer drag that adds one is drawn at once.
                    composition.timelines[t].layers[l].clips[c].effects =
                        composition.timelines[t].layers[l].clips[c].effects.compactMap { effect -> Effect? in
                            guard effect.kind != .transform else { return nil }
                            var bare = Effect.bare(effect)
                            bare.text = nil
                            return bare
                        }
                    composition.timelines[t].layers[l].clips[c].anchorPoint = AnimatedValue(.zero)
                }
            }
        }
    }

    /// Whether the only difference from `old` is clips' speed (and the
    /// clips after them moving to follow it), which only playing shows.
    func differsOnlyInSpeed(from old: StructureKey) -> Bool {
        composition.differsOnlyInSpeed(from: old.composition)
    }
}
