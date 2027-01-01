import CoreMedia
import Testing
@testable import AnimationMeetsVideo

/// What a double-click on a clip opens (`ClipDoubleClick`).
@MainActor
struct ClipDoubleClickTests {
    private func clip(_ source: ClipSource, _ kinds: [EffectKind] = []) -> TimelineClip {
        var clip = TimelineClip(source: source, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        clip.effects = kinds.map { Effect(kind: $0) }
        return clip
    }

    private func offered(nested: Bool = false, song: Bool = false, motion: Bool = true) -> ClipBlockHandlers.Offered {
        .init(
            openNested: nested, beatMatch: song, removeBeats: false, attachToMusic: false, setMusicPoint: false,
            motionDesign: motion, conformTimeline: false, addFreezeFrame: false
        )
    }

    private func opens(
        _ clip: TimelineClip, _ tool: TimelineTool = .arrow, over edge: TransitionEdge? = nil, locked: Bool = false,
        _ offered: ClipBlockHandlers.Offered? = nil
    ) -> ClipDoubleClick? {
        .opening(
            clip, with: tool, over: edge, isLocked: locked, offered: offered ?? self.offered(), designers: EffectDesignerKind.offered(for: clip)
        )
    }

    @Test func aDrawnClipOpensTheDesignerOfWhatItDraws() {
        #expect(opens(clip(.graphic, [.rectangle])) == .effect(.shape))
        #expect(opens(clip(.graphic, [.text])) == .effect(.text))
        #expect(opens(clip(.graphic, [.text, .rectangle])) == .effect(.shape))
        #expect(opens(clip(.graphic, [.path, .waveform])) == .effect(.waveform))
    }

    @Test func footageOpensTheColorDesignerWhateverIsOverIt() {
        #expect(opens(clip(.media(UUID()))) == .effect(.color))
        #expect(opens(clip(.media(UUID()), [.text])) == .effect(.color))
    }

    @Test func theRetimeToolOpensTheMotionDesigner() {
        let footage = clip(.media(UUID()))
        #expect(opens(footage, .retime) == .motion)
        #expect(opens(clip(.graphic, [.text]), .retime) == .motion)
        #expect(opens(footage, .retime, offered(motion: false)) == nil)
    }

    /// The rule is the main timeline's: a pattern's opens nothing.
    @Test func nothingOpensOnAPatternsTimeline() {
        var shape = clip(.graphic, [.rectangle])
        shape.transitionIn = ClipTransition(kind: .crossDissolve, duration: CMTime(value: 1, timescale: 1))
        for tool in TimelineTool.allCases {
            for edge in [nil, .leading] as [TransitionEdge?] {
                #expect(ClipDoubleClick.opening(
                    shape, with: tool, over: edge, inPattern: true, offered: offered(nested: true), designers: EffectDesignerKind.offered(for: shape)
                ) == nil)
            }
        }
    }

    @Test func songsAndNestedTimelinesOpenTheirOwn() {
        #expect(opens(clip(.media(UUID())), .arrow, offered(song: true, motion: false)) == .beatMatch)
        #expect(opens(clip(.timeline(UUID())), .arrow, offered(nested: true)) == .nested)
    }

    @Test func aTransitionOpensInsteadOfItsClip() {
        var footage = clip(.media(UUID()))
        footage.transitionIn = ClipTransition(kind: .crossDissolve, duration: CMTime(value: 1, timescale: 1))
        #expect(opens(footage, over: .leading) == .transition(.leading))
        // The retime tool reaches under it.
        #expect(opens(footage, .retime, over: .leading) == .motion)
    }

    @Test func otherToolsAndLockedClipsOpenNothing() {
        let footage = clip(.media(UUID()))
        for tool in [TimelineTool.blade, .trim, .loop] { #expect(opens(footage, tool) == nil) }
        #expect(opens(footage, locked: true) == nil)
        #expect(opens(footage, .retime, locked: true) == nil)
        #expect(opens(clip(.timeline(UUID())), locked: true, offered(nested: true)) == .nested)
    }
}
