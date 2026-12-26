import CoreMedia
import Foundation
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The effects panel with clips picked together on the timeline: it shows
/// the one leading them, and its edits go to the matching effects of all
/// of them (docs/effects.md, "Several clips at once").
@MainActor
struct EffectsPanelPickedClipsTests {
    /// Holds the project the panel edits through its binding.
    private final class Box {
        var project: EditingProject
        init(_ project: EditingProject) { self.project = project }
    }

    @MainActor
    private struct Fixture {
        let box: Box
        let timelineID: UUID
        let lead: UUID
        let other: UUID
        let state = EffectsPanelState()

        func panel(selection: TimelineSelection? = nil) -> EffectsPanel {
            EffectsPanel(
                project: Binding(get: { box.project }, set: { box.project = $0 }), timelineID: timelineID,
                selection: selection, playheadTime: .zero, state: state, onSeek: { _ in }, onSelectTransition: { _ in }
            )
        }

        func clip(_ id: UUID) -> TimelineClip { box.project.clipAndLayer(id, in: timelineID)!.clip }
    }

    /// Two video clips, each with a Transform, picked together.
    private func fixture() throws -> Fixture {
        var project = EditingProject.empty
        let a = MediaClip(name: "A.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: CMTime(value: 240, timescale: 24), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        let b = MediaClip(name: "B.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: CMTime(value: 240, timescale: 24), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        let firstAdded = project.importClip(a, intoTimeline: project.rootTimelineID)
        let secondAdded = project.importClip(b, intoTimeline: project.rootTimelineID)
        let first = try #require(firstAdded), second = try #require(secondAdded)
        let timelineID = project.rootTimelineID
        for id in [first.clipID, second.clipID] {
            project.editClip(id, in: timelineID) { $0.effects = [Effect(kind: .transform)] }
        }
        let f = Fixture(box: Box(project), timelineID: timelineID, lead: first.clipID, other: second.clipID)
        f.state.pickedClips = EffectsPanelState.PickedClips(timelineID: timelineID, ids: [first.clipID, second.clipID], lead: first.clipID)
        return f
    }

    @Test func showsTheLeadingClipAndEditsTheMatchingEffectOfEach() throws {
        let f = try fixture()
        let panel = f.panel()
        let shown = try #require(panel.selectedClip)
        #expect(shown.id == f.lead)
        #expect(panel.otherPickedClips == [f.other])

        let effect = shown.effects[0]
        panel.editControl(effect.controls[0].id, of: effect, in: shown) {
            $0.number = AnimatedValue(ComponentValue(values: [12, 34]))
        }
        #expect(f.clip(f.lead).effects[0].controls[0].number.value == ComponentValue(values: [12, 34]))
        #expect(f.clip(f.other).effects[0].controls[0].number.value == ComponentValue(values: [12, 34]))
    }

    @Test func deletingAnEffectDeletesItsMatches() throws {
        let f = try fixture()
        let panel = f.panel()
        let shown = try #require(panel.selectedClip)
        panel.delete(shown.effects[0], from: shown)
        #expect(f.clip(f.lead).effects.isEmpty)
        #expect(f.clip(f.other).effects.isEmpty)
    }

    @Test func anEffectsMenuActsOnTheEffectsPickedWithIt() throws {
        let f = try fixture()
        f.box.project.editClip(f.lead, in: f.timelineID) { $0.effects.append(Effect(kind: .color)) }
        f.box.project.editClip(f.lead, in: f.timelineID) { $0.effects.append(Effect(kind: .blending)) }
        let panel = f.panel()
        let shown = try #require(panel.selectedClip)
        let (transform, color, blending) = (shown.effects[0], shown.effects[1], shown.effects[2])
        let order = panel.rowOrder(shown)
        f.state.click(effect: transform.id, in: order, as: .only)
        f.state.click(effect: color.id, in: order, as: .toggle)
        #expect(panel.effectsActedOn(color, in: shown).map(\.id) == [transform.id, color.id])
        // One not picked acts alone.
        #expect(panel.effectsActedOn(blending, in: shown).map(\.id) == [blending.id])
    }

    @Test func oneClipSelectedEditsOnlyThatClip() throws {
        let f = try fixture()
        let layerID = try #require(f.box.project.clipAndLayer(f.other, in: f.timelineID)?.layer.id)
        let panel = f.panel(selection: TimelineSelection(timelineID: f.timelineID, layerID: layerID, timelineClipID: f.other))
        let shown = try #require(panel.selectedClip)
        #expect(shown.id == f.other)
        #expect(panel.otherPickedClips.isEmpty)
        panel.editEffect(shown.effects[0].id, in: shown) { $0.enabled = false }
        #expect(f.clip(f.other).effects[0].enabled == false)
        #expect(f.clip(f.lead).effects[0].enabled == true)
    }
}
