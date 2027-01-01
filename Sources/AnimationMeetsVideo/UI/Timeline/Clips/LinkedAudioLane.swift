import CoreMedia
import SwiftUI

/// The sound of a layer's video clips, shown under the clips when the layer's
/// waveform button is on. Each block sits under the clip it belongs to and
/// moves with it; detaching makes it a clip of its own. Those too narrow
/// for a label are drawn together (`LinkedAudioSlivers`).
struct LinkedAudioLane: View {
    let layer: TimelineLayer
    let project: EditingProject
    let pixelsPerSecond: CGFloat
    let width: CGFloat
    let height: CGFloat
    /// Draws each block's channels apart.
    let showsChannels: Bool
    let visibleX: ClosedRange<CGFloat>
    let onSelectClip: (TimelineClip) -> Void
    /// Nil in a pattern, which has no layers of sound.
    let onDetachAudio: ((UUID) -> Void)?

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// How much of the page turned to next, playing, is built.
    @Environment(TimelinePageAhead.self) private var pageAhead: TimelinePageAhead?
    /// Where the pointer is over the lane, kept as a place in the view, as
    /// a row's is (`SliverActions`).
    @State private var pointer = SliverActions()
    /// The clip last under the pointer, read so its menu is made when it
    /// changes.
    @State private var hoveredClipID: UUID?

    /// One clip in view: its place, and the part of it drawn.
    private struct Block: Identifiable {
        let clip: TimelineClip
        let x: CGFloat
        let drawnX: CGFloat
        let width: CGFloat
        var id: UUID { clip.id }
    }

    /// The clips in view that have linked audio, parted into those with a
    /// block of their own and those drawn together. With VoiceOver on,
    /// which goes through them one by one, every one has its block.
    private var parted: (blocks: [Block], slivers: [Block]) {
        var blocks: [Block] = [], slivers: [Block] = []
        let ahead = pageAhead?.past(visibleX, pixelsPerSecond: pixelsPerSecond)
        for clip in layer.clips {
            let x = clip.startOffset.seconds * pixelsPerSecond
            let clipWidth = max(2, clip.placedDuration.seconds * pixelsPerSecond)
            let view = ahead.flatMap { x > visibleX.upperBound && x <= $0.limit ? $0.page : nil } ?? visibleX
            let drawnMinX = max(x, view.lowerBound - 4)
            let drawnMaxX = min(x + clipWidth, view.upperBound + 4)
            guard drawnMaxX > drawnMinX, project.hasLinkedAudio(clip) else { continue }
            let block = Block(clip: clip, x: x, drawnX: drawnMinX, width: drawnMaxX - drawnMinX)
            // By the clip's whole width, so a wide one half out of view
            // keeps its block.
            if clipWidth < ClipBlockView.detailWidth, !voiceOver { slivers.append(block) } else { blocks.append(block) }
        }
        return (blocks, slivers)
    }

    var body: some View {
        let parted = parted
        ZStack(alignment: .topLeading) {
            if !parted.slivers.isEmpty {
                let _ = hoveredClipID
                let _ = pointer.onClick = { x in
                    if let clip = clip(atX: x, among: parted.slivers) { onSelectClip(clip) }
                }
                LinkedAudioSlivers(slivers: parted.slivers.map(sliver), height: height, splitsChannels: showsChannels, actions: pointer)
                    .equatable()
                    .contextMenu {
                        if let onDetachAudio, let x = pointer.pointerViewX, let clip = clip(atX: visibleX.lowerBound + x, among: parted.slivers) {
                            Button("Detach Audio") { onDetachAudio(clip.id) }
                        }
                    }
            }
            ForEach(parted.blocks) { block in
                blockView(block)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .onContinuousHover { phase in
            guard case .active(let location) = phase else { return }
            pointer.pointerViewX = location.x - visibleX.lowerBound
            let clipID = clip(atX: location.x, among: parted.slivers)?.id
            if hoveredClipID != clipID { hoveredClipID = clipID }
        }
    }

    private func clip(atX x: CGFloat, among slivers: [Block]) -> TimelineClip? {
        let clips = slivers.map(\.clip)
        let id = LayerClipRow.clipID(atX: x, among: clips, pixelsPerSecond: pixelsPerSecond)
        return clips.first { $0.id == id }
    }

    private func blockView(_ block: Block) -> some View {
        let clip = block.clip
        return HStack(spacing: Design.Space.tight) {
            Image(systemName: clip.soundMuted ? "speaker.slash.fill" : "waveform")
            Text(clip.soundMuted ? "Linked audio, muted" : "Linked audio")
                .lineLimit(1)
        }
        .font(Design.Typeface.micro)
        .foregroundStyle(Design.textOnColor.opacity(0.9))
        .padding(.leading, Design.Space.close)
        .frame(width: block.width, height: height, alignment: .leading)
        .background {
            if let sound = sound(of: block) {
                ClipWaveform(url: sound.url, fileTimes: sound.times, width: block.width, height: height, splitsChannels: showsChannels)
            }
        }
        .background(Design.clipFill(Design.ClipTone.audio.color, selected: false))
        .saturation(clip.soundMuted ? 0 : 1)
        .clipShape(RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                .strokeBorder(Design.bevelEdge, lineWidth: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture { onSelectClip(clip) }
        .contextMenu {
            if let onDetachAudio { Button("Detach Audio") { onDetachAudio(clip.id) } }
        }
        .offset(x: block.drawnX)
    }

    private func sliver(_ block: Block) -> LinkedAudioSlivers.Sliver {
        let sound = sound(of: block)
        return LinkedAudioSlivers.Sliver(x: block.drawnX, width: block.width, isMuted: block.clip.soundMuted, url: sound?.url, times: sound?.times)
    }

    /// The drawn part of a block's sound, as on a clip of sound alone; nil
    /// where the lane is too short to show it.
    private func sound(of block: Block) -> (url: URL, times: WaveformFileTimes)? {
        let clip = block.clip
        guard showsChannels || ClipWaveform.strength(atHeight: height) > 0,
              case .media(let media) = project.resolvedInfo(for: clip.source), let url = media.url
        else { return nil }
        if clip.loop != nil {
            return (url, ClipBlockView.waveformFileTimes(
                of: clip, media: media, pixelsPerSecond: pixelsPerSecond, inset: block.drawnX - block.x, width: block.width
            ))
        }
        let into = CMTime(seconds: Double((block.drawnX - block.x) / pixelsPerSecond), preferredTimescale: 600)
        let start = clip.sourceTime(atTimelineTime: CMTimeAdd(clip.startOffset, into))
        return (url, .linear(start: media.fileTime(forSourceTime: start).seconds, secondsPerPoint: clip.speed(atSource: clip.trimStart) / 100 / Double(pixelsPerSecond)))
    }
}

/// The blocks of a lane too narrow for a label, drawn at once, as a row's
/// narrow clips are (`ClipSlivers`): with a view, a menu and a canvas each,
/// 600 of them took 131 to 143 ms a zoom step (code-review-notes.md,
/// F222). Their sound is drawn too, since together it shows where the
/// layer is loud.
struct LinkedAudioSlivers: View, Equatable {
    struct Sliver: Equatable {
        /// In the lane's own coordinates.
        var x: CGFloat
        var width: CGFloat
        var isMuted = false
        /// The file its sound is read from, and when; nil when not drawn.
        var url: URL?
        var times: WaveformFileTimes?
    }

    let slivers: [Sliver]
    let height: CGFloat
    let splitsChannels: Bool
    /// What a click does, as it is now; not compared.
    let actions: SliverActions

    nonisolated static func == (lhs: LinkedAudioSlivers, rhs: LinkedAudioSlivers) -> Bool {
        MainActor.assumeIsolated {
            lhs.slivers == rhs.slivers && lhs.height == rhs.height && lhs.splitsChannels == rhs.splitsChannels && lhs.actions === rhs.actions
        }
    }

    var body: some View {
        let origin = slivers.map(\.x).min() ?? 0
        let end = slivers.map { $0.x + $0.width }.max() ?? origin
        let waveforms = waveforms
        Canvas(rendersAsynchronously: true) { [slivers, height, splitsChannels] context, _ in
            context.translateBy(x: -origin, y: 0)
            Self.draw(slivers, waveforms: waveforms, height: height, splitsChannels: splitsChannels, in: context)
        }
        .frame(width: end - origin, height: height)
        .contentShape(SliverHitShape(spans: slivers.map { ($0.x - origin, $0.width) }))
        .gesture(SpatialTapGesture().onEnded { [actions] in actions.onClick($0.location.x + origin) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Linked audio of \(slivers.count) narrow clips")
        .accessibilityHint("Zoom in to reach each of them")
        .offset(x: origin)
    }

    /// The waveforms of the files the slivers play, those read so far.
    private var waveforms: [URL: Waveform] {
        var found: [URL: Waveform] = [:]
        for url in Set(slivers.compactMap(\.url)) {
            if let waveform = WaveformCache.shared.waveform(for: url), !waveform.peaks.isEmpty { found[url] = waveform }
        }
        return found
    }

    private nonisolated static func draw(_ slivers: [Sliver], waveforms: [URL: Waveform], height: CGFloat, splitsChannels: Bool, in context: GraphicsContext) {
        var rims = Path()
        for muted in [false, true] {
            var fill = Path()
            for sliver in slivers where sliver.isMuted == muted {
                let rect = CGRect(x: sliver.x, y: 0, width: sliver.width, height: height)
                fill.addPath(shape(rect))
                rims.addPath(shape(rect.insetBy(dx: min(1, rect.width) / 2, dy: 0.5)))
            }
            if !fill.isEmpty { context.fill(fill, with: .style(Design.clipFill(Design.ClipTone.audio.color, selected: false, enabled: !muted))) }
        }
        var bars = Path(), lines = Path()
        for sliver in slivers {
            guard let url = sliver.url, let times = sliver.times, let waveform = waveforms[url] else { continue }
            let bands: [Int?] = splitsChannels ? waveform.channels.indices.map { $0 } : [nil]
            let bandHeight = height / CGFloat(bands.count)
            for (index, channel) in bands.enumerated() {
                let band = CGRect(x: sliver.x, y: CGFloat(index) * bandHeight, width: sliver.width, height: bandHeight)
                bars.addPath(ClipWaveform.bars(of: waveform, at: times, channel: channel, in: band))
                if index > 0 { lines.addRect(CGRect(x: sliver.x, y: band.minY - 0.5, width: sliver.width, height: 1)) }
            }
        }
        var sound = context
        sound.opacity = ClipWaveform.opacity(atHeight: height, splitsChannels: splitsChannels)
        sound.fill(bars, with: .color(Design.textOnColor))
        sound.fill(lines, with: .color(.black.opacity(0.35)))
        context.stroke(rims, with: .style(Design.bevelEdge), lineWidth: 1)
    }

    private nonisolated static func shape(_ rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: min(Design.Radius.chip, rect.width / 2), style: .continuous)
    }
}
