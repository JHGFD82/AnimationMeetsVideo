import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct ProjectChangeTests {
    private static func media(_ name: String = "Interview") -> MediaClip {
        MediaClip(
            name: name, kind: .video, url: nil,
            duration: CMTime(seconds: 5, preferredTimescale: 600),
            frameRate: 24, colorSpace: .rec709, codecName: "Stub"
        )
    }

    private static let second = CMTime(seconds: 1, preferredTimescale: 600)

    /// A project with one clip on one layer of its main timeline.
    private static func oneClip() -> (project: EditingProject, layerID: UUID, clipID: UUID) {
        var project = EditingProject.empty
        let placed = project.importClip(media(), intoTimeline: project.rootTimelineID)!
        return (project, placed.layerID, placed.clipID)
    }

    private func step(_ before: EditingProject, _ change: (inout EditingProject) -> Void) -> ProjectChange.Step? {
        var after = before
        change(&after)
        return ProjectChange.step(from: before, to: after)
    }

    private func name(_ before: EditingProject, _ change: (inout EditingProject) -> Void) -> String? {
        step(before, change)?.name
    }

    @Test func namesKeywordEditsOnOneOrManyClips() {
        var project = EditingProject.empty
        let a = Self.media(), b = Self.media("B-roll")
        project.clips = [a, b]
        let whole = { (clip: MediaClip) in MediaPiece(assetID: clip.id, start: .zero, end: clip.duration) }
        #expect(name(project) { $0.addKeyword("beach", to: [whole(a)]) } == "Edit Keywords of Interview")
        #expect(name(project) { $0.addKeyword("beach", to: [whole(a), whole(b)]) } == "Edit Keywords of 2 Clips")
        // Renaming as well is not only keywords.
        #expect(name(project) {
            $0.addKeyword("beach", to: [whole(a)])
            $0.renameMedia(a.id, to: "Talk")
        } == "Rename Interview to \u{201C}Talk\u{201D}")
    }

    @Test func namesClipsPutInTheClipBinAndTakenOut() {
        var project = EditingProject.empty
        let a = Self.media(), b = Self.media("B-roll")
        project.clips = [a, b]
        let whole = { (clip: MediaClip) in MediaPiece(assetID: clip.id, start: .zero, end: clip.duration) }
        #expect(name(project) { $0.stow([whole(a)]) } == "Add Interview to Clip Bin")
        #expect(name(project) { $0.stow([whole(a), whole(b)]) } == "Add 2 Clips to Clip Bin")
        let ids = project.stow([whole(a), whole(b)])
        #expect(name(project) { $0.takeFromBin([ids[1]]) } == "Remove B-roll from Clip Bin")
        // Used on a timeline, the step is the timeline's, one for both.
        let used = name(project) {
            $0.addPieces([whole(a)], intoTimeline: $0.rootTimelineID)
            $0.takeFromBin([ids[0]])
        }
        #expect(used?.contains("Clip Bin") == false)
    }

    @Test func namesCorrectionsOfSinging() {
        var project = EditingProject.empty
        let song = Self.media("Song")
        project.clips = [song]
        #expect(name(project) { $0.correctSinging(SungRanges([1...2]), ofAsset: song.id) } == "Edit Singing of Song")
        project.correctSinging(SungRanges([]), ofAsset: song.id)
        #expect(name(project) { $0.correctSinging(nil, ofAsset: song.id) } == "Use Detected Singing of Song")
    }

    @Test func namesKeywordsMadeDeletedAndRenamed() {
        var project = EditingProject.empty
        let a = Self.media()
        project.clips = [a]
        let whole = MediaPiece(assetID: a.id, start: .zero, end: a.duration)
        #expect(name(project) { $0.createKeyword("drone") } == "New Keyword \u{201C}drone\u{201D}")
        project.createKeyword("drone")
        project.addKeyword("beach", to: [whole])
        #expect(name(project) { $0.deleteKeyword("drone") } == "Delete Keyword \u{201C}drone\u{201D}")
        #expect(name(project) { $0.deleteKeyword("beach") } == "Delete Keyword \u{201C}beach\u{201D}")
        #expect(name(project) { $0.renameKeyword("drone", to: "aerial") } == "Rename Keyword \u{201C}drone\u{201D} to \u{201C}aerial\u{201D}")
        // Renamed onto one the clip has: the two join.
        #expect(name(project) {
            $0.addKeyword("drone", to: [whole])
            $0.renameKeyword("beach", to: "drone")
        } != nil)
        #expect(name(project) { $0.removeKeywordFromAllClips("beach") } == "Edit Keywords of Interview")
    }

    @Test func namesEditingInfoOfSeveralFiles() {
        var project = EditingProject.empty
        let a = Self.media("a"), b = Self.media("b")
        project.clips = [a, b]
        var edit = MediaInfoBulkEdit()
        edit.series = .set("Show")
        let name = name(project) { $0.editInfo(ofAssets: [a.id, b.id], edit) }
        #expect(name == "Edit Info of 2 Files")
        // Renaming them together, from the info editor, is that too.
        var rename = MediaInfoBulkEdit()
        rename.name = .set("Pilot")
        #expect(self.name(project) { $0.editInfo(ofAssets: [a.id, b.id], rename) } == "Edit Info of 2 Files")
    }

    @Test func namesEditingInfo() {
        var project = EditingProject.empty
        let a = Self.media()
        project.clips = [a]
        let name = name(project) { $0.setNameAndInfo(ofAsset: a.id, name: "Pilot", info: MediaInfo(season: 1, episode: 1)) }
        #expect(name == "Edit Info of Interview")
        // Closing the editor with nothing changed leaves no step.
        let none = step(project) { $0.setNameAndInfo(ofAsset: a.id, name: "Interview", info: MediaInfo()) }
        #expect(none == nil)
    }

    @Test func nothingChangedHasNoStep() {
        let project = EditingProject.empty
        #expect(ProjectChange.step(from: project, to: project) == nil)
    }

    @Test func namesWhatWasDoneToWhichMedia() {
        let project = EditingProject.empty
        #expect(name(project) { $0.name = "Trailer" } == "Rename Project to \u{201C}Trailer\u{201D}")
        #expect(name(project) { $0.clips.append(Self.media()) } == "Import Interview")
        #expect(name(project) { $0.clips += [Self.media(), Self.media("B-roll")] } == "Import 2 Files")
    }

    @Test func placingMediaNamesTheClipAndLayer() {
        let project = EditingProject.empty
        #expect(name(project) { _ = $0.importClip(Self.media(), intoTimeline: $0.rootTimelineID) }
                == "Add Interview to \u{201C}Video 1\u{201D}")
    }

    @Test func namesWhatWasDoneToWhichClip() {
        let (project, layerID, clipID) = Self.oneClip()
        let timelineID = project.rootTimelineID
        let clip = "Interview"
        #expect(name(project) { $0.split(clipID, in: timelineID, layer: layerID, atTimelineTime: Self.second) } == "Split \(clip)")
        #expect(name(project) { $0.deleteClip(clipID, in: timelineID, layer: layerID) } == "Delete \(clip)")
        #expect(name(project) { $0.moveClip(clipID, in: timelineID, layer: layerID, to: Self.second) } == "Move \(clip)")
        #expect(name(project) { project in
            project.updateLayer(layerID, in: timelineID) { $0.clips[0].trimEnd = Self.second }
        } == "Trim End of \(clip)")
        #expect(name(project) { project in
            project.updateLayer(layerID, in: timelineID) { $0.clips[0].enabled = false }
        } == "Turn Off \(clip)")
        #expect(name(project) { project in
            project.updateLayer(layerID, in: timelineID) { $0.clips[0].soundMuted = true }
        } == "Mute \(clip)")
    }

    /// Once a video's scenes are known, a clip is named by the scene it
    /// plays, or the scenes, as numbered in the Clips list.
    @Test func namesTheSceneAClipPlays() {
        let (project, layerID, clipID) = Self.oneClip()
        let timelineID = project.rootTimelineID
        func at(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
        let ranges = [
            SceneRange(start: at(0), end: at(1), origin: .auto),
            SceneRange(start: at(1), end: at(3), origin: .auto),
            SceneRange(start: at(3), end: at(5), origin: .auto),
        ]
        let scenes: ProjectChange.SceneLookup = { _, _ in ranges }
        func trimmed(_ start: Double, _ end: Double) -> EditingProject {
            var project = project
            project.updateLayer(layerID, in: timelineID) { layer in
                layer.clips[0].trimStart = at(start)
                layer.clips[0].trimEnd = at(end)
            }
            return project
        }
        let inSecond = trimmed(1, 3)
        var moved = inSecond
        moved.moveClip(clipID, in: timelineID, layer: layerID, to: at(10))
        #expect(ProjectChange.step(from: inSecond, to: moved, scenes: scenes)?.name == "Move Scene 2 of Interview")

        let across = trimmed(0.5, 4)
        var turnedOff = across
        turnedOff.updateLayer(layerID, in: timelineID) { $0.clips[0].enabled = false }
        #expect(ProjectChange.step(from: across, to: turnedOff, scenes: scenes)?.name == "Turn Off Scenes 1–3 of Interview")
    }

    @Test func shortensLongFileNamesKeepingTheExtension() {
        #expect(ProjectChange.shortened(fileName: "video.mp4") == "video.mp4")
        let long = ProjectChange.shortened(fileName: "Interview with the director, take 12 final.mov")
        #expect(long.count == ProjectChange.longestFileName)
        #expect(long.hasSuffix(".mov"))
        #expect(long.contains("…"))
    }

    @Test func namesTheEffectAndControlChanged() throws {
        var (project, layerID, clipID) = Self.oneClip()
        let timelineID = project.rootTimelineID
        let added = step(project) { $0.addEffect(.transform, toClip: clipID, in: timelineID) }
        #expect(added?.name == "Add Transform to Interview")

        project.addEffect(.transform, toClip: clipID, in: timelineID)
        let effect = try #require(project.clipAndLayer(clipID, in: timelineID)?.clip.effects.first)
        let control = try #require(effect.controls.first)
        let changed = name(project) { project in
            project.updateLayer(layerID, in: timelineID) { layer in
                layer.clips[0].effects[0].controls[0].enabled.toggle()
            }
        }
        #expect(changed == "Change Transform \(control.kind.name) on Interview")
    }

    @Test func namesTimelineEdits() {
        let (project, _, _) = Self.oneClip()
        #expect(name(project) {
            _ = $0.addTimeline(name: "B", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
        } == "New Timeline \u{201C}B\u{201D}")
        #expect(name(project) { $0.timelines[0].name = "Cut" } == "Rename Timeline to \u{201C}Cut\u{201D}")
    }

    /// Each change to a section is named for the section, so Undo says
    /// which one it brings back.
    @Test func namesTheSectionChanged() throws {
        var (project, _, _) = Self.oneClip()
        let timelineID = project.rootTimelineID
        let made = project.addSection(named: "Chorus", in: timelineID, from: .zero, to: CMTimeMultiply(Self.second, multiplier: 2))
        let id = try #require(made)
        #expect(name(project) { $0.addSection(named: "Bridge", in: timelineID, from: CMTimeMultiply(Self.second, multiplier: 3), to: CMTimeMultiply(Self.second, multiplier: 4)) }
            == "Add Section \u{201C}Bridge\u{201D}")
        #expect(name(project) { $0.deleteSection(id, in: timelineID) } == "Delete Section \u{201C}Chorus\u{201D}")
        #expect(name(project) { $0.renameSection(id, in: timelineID, to: "Hook") } == "Rename Section \u{201C}Chorus\u{201D} to \u{201C}Hook\u{201D}")
        #expect(name(project) { $0.moveSection(id, in: timelineID, to: Self.second) } == "Move Section \u{201C}Chorus\u{201D}")
        #expect(name(project) { $0.setSectionEdge(id, edge: .end, in: timelineID, to: CMTimeMultiply(Self.second, multiplier: 3)) }
            == "Resize Section \u{201C}Chorus\u{201D}")
    }

    /// Two clips cut from one file read the same, but moving one is not
    /// moving the other, so their steps must not merge.
    @Test func theSameEditToDifferentClipsHasADifferentIdentity() throws {
        var project = EditingProject.empty
        let media = Self.media()
        let placed = project.importClip(media, intoTimeline: project.rootTimelineID)
        let first = try #require(placed)
        let timelineID = project.rootTimelineID
        project.split(first.clipID, in: timelineID, layer: first.layerID, atTimelineTime: Self.second)
        let clips = try #require(project.timeline(id: timelineID)?.layer(id: first.layerID)?.clips)
        let later = CMTime(seconds: 10, preferredTimescale: 600)

        let moveA = step(project) { $0.moveClip(clips[1].id, in: timelineID, layer: first.layerID, to: later) }
        let moveB = step(project) { $0.moveClip(clips[0].id, in: timelineID, layer: first.layerID, to: later) }
        #expect(moveA?.name == moveB?.name)
        #expect(moveA?.identity != moveB?.identity)
    }

    @Test func namesMarkerEditsByWhatTheyAreOn() throws {
        var (project, _, clipID) = Self.oneClip()
        let timelineID = project.rootTimelineID
        let made = project.addSection(named: "Chorus", in: timelineID, from: .zero, to: Self.second)
        let section = try #require(made)
        let half = CMTime(value: 1, timescale: 2)
        let timelineName = try #require(project.timeline(id: timelineID)).name
        #expect(name(project) { $0.toggleMarkers(on: [.clip(clipID)], at: half, in: timelineID) } == "Add Marker to Interview")
        #expect(name(project) { $0.toggleMarkers(on: [.section(section)], at: half, in: timelineID) } == "Add Marker to Section \u{201C}Chorus\u{201D}")
        #expect(name(project) { $0.toggleMarkers(on: [.timeline], at: half, in: timelineID) } == "Add Marker to \u{201C}\(timelineName)\u{201D}")

        project.toggleMarkers(on: [.clip(clipID)], at: half, in: timelineID)
        let marker = try #require(project.timeline(id: timelineID)?.placedMarkers().first)
        #expect(name(project) { $0.moveMarker(marker.id, in: timelineID, to: .zero) } == "Move Marker on Interview")
        #expect(name(project) { $0.renameMarker(marker.id, in: timelineID, to: "Hit") } == "Rename Marker on Interview")
        #expect(name(project) { $0.deleteMarker(marker.id, in: timelineID) } == "Delete Marker from Interview")
    }

    /// docs/bar-colors.md, "Undo names": recolors are named for what they
    /// recolor, and a quick run of them on the same bars is one step.
    @Test func namesColorsAndClearLayer() throws {
        var (project, layerID, clipID) = Self.oneClip()
        let timelineID = project.rootTimelineID
        let red = BarColor(0xDF6862), teal = BarColor(0x05A7A7)
        #expect(name(project) { $0.setColor(red, ofClips: [clipID], in: timelineID) } == "Change Color of Interview")

        project.split(clipID, in: timelineID, layer: layerID, atTimelineTime: Self.second)
        let ids = try #require(project.timeline(id: timelineID)?.layer(id: layerID)?.clips.map(\.id))
        #expect(name(project) { $0.setColor(red, ofClips: Set(ids), in: timelineID) } == "Change Color of 2 Clips")
        #expect(name(project) { $0.clearLayer(layerID, in: timelineID) } == "Clear Layer \u{201C}Video 1\u{201D}")

        // Two colors one after the other on the same clips: the same identity.
        var once = project
        once.setColor(red, ofClips: Set(ids), in: timelineID)
        let first = ProjectChange.step(from: project, to: once)
        let second = step(once) { $0.setColor(teal, ofClips: Set(ids), in: timelineID) }
        #expect(first?.identity == second?.identity)

        let made = project.addSection(named: "Chorus", in: timelineID, from: .zero, to: Self.second)
        let section = try #require(made)
        #expect(name(project) { $0.setColor(teal, ofSection: section, in: timelineID) } == "Change Color of Section \u{201C}Chorus\u{201D}")
    }

    @Test func theSameEditToTheSameClipKeepsItsIdentity() {
        let (project, layerID, clipID) = Self.oneClip()
        let timelineID = project.rootTimelineID
        var moved = project
        moved.moveClip(clipID, in: timelineID, layer: layerID, to: Self.second)
        let first = ProjectChange.step(from: project, to: moved)
        let again = step(moved) { $0.moveClip(clipID, in: timelineID, layer: layerID, to: CMTime(seconds: 2, preferredTimescale: 600)) }
        #expect(first?.identity == again?.identity)
        let trimmed = step(moved) { project in
            project.updateLayer(layerID, in: timelineID) { $0.clips[0].trimEnd = Self.second }
        }
        #expect(trimmed?.identity != first?.identity)
    }
}
