import SwiftUI

/// A clip's name and the marks beside it: what kind of source it is, its
/// sound, effects, paste changes, pass through, time and shutter settings,
/// and how many times it repeats.
/// Nothing in it depends on zoom, so the block marks it `.equatable()` and
/// a zoom redraws every clip's shape without building its label again.
struct ClipLabelRow: View, Equatable {
    var name: String
    /// The symbol of a nested timeline or pattern; nil for other clips.
    var nestedSymbol: String?
    var isAudioStream: Bool
    var hasLinkedAudio: Bool
    /// Shows the sound's badge struck through.
    var soundMuted: Bool
    var effectCount: Int
    var hasPasteChanges: Bool
    var passesThrough: Bool
    /// The clock's help text, nil for a clip with default time settings.
    var timeHelp: String?
    var hasShutter: Bool
    /// How many times a looped clip repeats ("4", "3.3"); nil for one that
    /// isn't looped.
    var iterations: String?
    /// The name's and badges' color: `textOnColor`, or on a color the
    /// person gave the clip, whichever of white and black reads
    /// (`Design.ink`).
    var ink: Color = Design.textOnColor

    var body: some View {
        HStack(spacing: Design.Space.tight) {
            if let nestedSymbol {
                Image(systemName: nestedSymbol)
                    .font(Design.Typeface.micro)
            } else if isAudioStream {
                Image(systemName: "waveform")
                    .font(Design.Typeface.micro)
            }
            Text(name)
                .font(Design.Typeface.label)
                .lineLimit(1)
                .layoutPriority(-1)
            HStack(spacing: Design.Space.tight) {
                if soundMuted {
                    Image(systemName: "speaker.slash.fill")
                        .font(Design.Typeface.micro)
                        .help("Its sound is muted; unmute it from the clip's menu, or detach it to play it on a layer of its own")
                } else if hasLinkedAudio {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(Design.Typeface.micro)
                        .help("Plays its own sound; show it with the layer's waveform button")
                }
                if effectCount > 0 {
                    HStack(spacing: 2) {
                        Image(systemName: "wand.and.stars")
                        Text("\(effectCount)").font(Design.Typeface.numericMicro)
                    }
                    .font(Design.Typeface.micro)
                    .help("\(effectCount) effect\(effectCount == 1 ? "" : "s") in its stacks")
                }
                if hasPasteChanges {
                    Image(systemName: Design.Symbol.warning)
                        .font(Design.Typeface.micro)
                        .help("Effects pasted onto this clip have changes to resolve before it can be exported")
                }
                if passesThrough {
                    Image(systemName: "square.stack.3d.down.right")
                        .font(Design.Typeface.micro)
                        .help("Passes through: its layers are drawn into the timeline it is placed in")
                }
                if let timeHelp {
                    Image(systemName: "clock")
                        .font(Design.Typeface.micro)
                        .help(timeHelp)
                }
                if hasShutter {
                    Image(systemName: "camera.aperture")
                        .font(Design.Typeface.micro)
                        .help("Motion blur or trails")
                }
                if let iterations {
                    HStack(spacing: 2) {
                        Image(systemName: Design.Symbol.loopedClip)
                        Text("×\(iterations)").font(Design.Typeface.numericMicro)
                    }
                    .font(Design.Typeface.micro)
                    .help("Looped: plays the same footage \(iterations) times")
                }
            }
            // Quieter than the name, but no lower than 90%:
            // dimmer fails 4.5:1 on the fill (see `clipFill`).
            .foregroundStyle(ink.opacity(0.9))
        }
        .foregroundStyle(ink)
    }
}
