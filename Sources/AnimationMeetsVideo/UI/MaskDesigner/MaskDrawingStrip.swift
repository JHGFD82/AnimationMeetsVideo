import CoreMedia
import SwiftUI

/// Along the Mask Designer, a small picture of each of the shot's drawings,
/// with what the mask cuts tinted, so that a drawing it slips on shows
/// without playing the shot (docs/mask-designer.md, "The strip of
/// drawings"). A click goes to a drawing; a diamond marks those where the
/// picked part has a shape of its own.
struct MaskDrawingStrip: View {
    let hud: KeyframeGraphHUDs
    let design: MaskDesign
    let timelineID: UUID
    /// The part picked, if one is.
    let part: Effect?

    static let tileHeight: CGFloat = 48
    static let height: CGFloat = 60

    @Environment(RenderScheduler.self) private var renderer: RenderScheduler?

    private var subject: MaskDrawings.Subject {
        // The index says nothing as it changes; its version does.
        _ = renderer?.viewerCopies.version
        return MaskDrawings.Subject(
            project: hud.project, timelineID: timelineID, clipID: design.clipID, maskID: design.maskID, solo: design.isSolo ? part?.id : nil,
            copies: renderer?.viewerCopies.index, mattes: renderer?.subjectMasks.version ?? 0
        )
    }

    /// As wide as the timeline's shape makes it.
    static func tileSize(of frame: CGSize) -> CGSize {
        let shape = frame.width > 0 && frame.height > 0 ? frame.width / frame.height : 16.0 / 9
        return CGSize(width: (tileHeight * shape).rounded().clamped(between: 24, and: 140), height: tileHeight)
    }

    var body: some View {
        let drawings = design.drawings, all = drawings.all
        let timeline = hud.project.timeline(id: timelineID)
        let clip = hud.project.clipAndLayer(design.clipID, in: timelineID)?.clip
        let size = Self.tileSize(of: timeline?.frameSize ?? .zero)
        ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                LazyHStack(spacing: Design.Space.tight) {
                    ForEach(all) { drawing in
                        MaskDrawingTile(
                            drawings: drawings, drawing: drawing, size: size, isCurrent: drawings.current == drawing.start,
                            shapeOf: ownShape(on: drawing, clip, timeline) ? part?.displayName : nil
                        ) { hud.onSeek(drawing.start) }
                    }
                    if !drawings.isDone {
                        ProgressView()
                            .controlSize(.mini)
                            .padding(.horizontal, Design.Space.step)
                            .help("Looking through the clip for its drawings")
                            .accessibilityLabel("Looking for drawings")
                    }
                }
                .padding(.horizontal, Design.Space.step)
                .frame(height: Self.height)
            }
            .scrollIndicators(.never)
            .onChange(of: drawings.current) { _, now in
                // Playing, the strip stays where it is, to be looked over.
                if let now, hud.playback?.isPlaying != true { scroller.scrollTo(now) }
            }
        }
        .frame(height: Self.height)
        .background(Design.Surface.sunken.color)
        .background { Follower(hud: hud, key: KeyframeDesignerKey(timelineID: timelineID, clipID: design.clipID), drawings: drawings) }
        .onChange(of: subject, initial: true) { _, now in drawings.follow(now) }
        .onDisappear { drawings.stop() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Drawings")
    }

    private func ownShape(on drawing: MaskDrawings.Drawing, _ clip: TimelineClip?, _ timeline: Timeline?) -> Bool {
        guard let part, let clip, let timeline else { return false }
        return clip.hasShape(part, ofItsOwnFrom: drawing.start, to: drawing.next, frame: timeline.frameDuration)
    }

    /// A view of its own, since it alone follows playing.
    private struct Follower: View {
        let hud: KeyframeGraphHUDs
        let key: KeyframeDesignerKey
        let drawings: MaskDrawings

        var body: some View {
            Color.clear
                .onChange(of: hud.timelineTime(over: key), initial: true) { _, now in drawings.show(now) }
                .onChange(of: hud.playback?.isPlaying == true, initial: true) { _, playing in drawings.isPaused = playing }
        }
    }
}

private struct MaskDrawingTile: View {
    let drawings: MaskDrawings
    let drawing: MaskDrawings.Drawing
    let size: CGSize
    let isCurrent: Bool
    /// The picked part's name, when it has a shape of its own here.
    let shapeOf: String?
    let onGo: () -> Void

    @State private var picture: CGImage?

    private var length: String? {
        drawing.frames.map { $0 == 1 ? "1 frame" : "\($0) frames" }
    }

    private var shape: String? { shapeOf.map { "\($0) has a shape of its own here" } }

    var body: some View {
        Button(action: onGo) {
            ZStack(alignment: .bottomLeading) {
                Design.Surface.well.color
                if let picture = picture ?? drawings.kept(at: drawing.start) {
                    Image(decorative: picture, scale: 1).resizable()
                }
                if shapeOf != nil {
                    Image(systemName: "diamond.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(Design.keyframe)
                        .padding(3)
                        .background(Design.Surface.well.color.opacity(0.8), in: RoundedRectangle(cornerRadius: Design.Radius.chip))
                        .padding(2)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: Design.Radius.chip))
            .overlay {
                RoundedRectangle(cornerRadius: Design.Radius.chip)
                    .strokeBorder(isCurrent ? Design.playhead : Design.hairline, lineWidth: isCurrent ? 2 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help((["Go to drawing \(drawing.number)", length, shape] as [String?]).compactMap { $0 }.joined(separator: ". "))
        .accessibilityLabel("Drawing \(drawing.number)")
        .accessibilityValue([length, shape].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .task(id: drawings.version) {
            if let made = await drawings.picture(at: drawing.start) { picture = made }
        }
    }
}
