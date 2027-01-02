# Scene cuts and virtual clips

Status: **core implemented**: frame scoring, cut detection, saved scores and
edits, the browser scene list, preview, merge, the sensitivity slider, and
placing scenes on the timeline. The browser UI is compile-checked and its
logic is unit tested, but it has not been exercised on screen yet. What is
not built yet is listed under [Not implemented yet](#not-implemented-yet).

The app is built for editing existing long-form footage that already
contains cuts. This document describes how the app finds those cuts and lets
the browser present one media file as a list of scenes that can be dropped
onto the timeline.

## The key idea: scenes are derived, not stored

Separating a file into scenes **does not split, copy, or re-encode the
file.** The video file on disk is never touched. A scene is only a range of
the asset's own time (`SceneRange`: start, end, and whether the cut that
starts it is automatic or manual).

Scene ranges themselves are **not saved**. They are computed from two things:

1. the asset's saved per-frame change scores, and
2. the person's hand-made edits (`SceneEdits`), plus the project default
   sensitivity.

That is why changing a sensitivity updates scenes instantly and why a
re-detect can never lose hand corrections: automatic cuts are recomputed,
while everything the person did is stored separately and re-applied.

The timeline already represents a clip as "an asset plus a trim start and trim
end", so dropping a scene onto the timeline creates an ordinary timeline clip
with those trims. No new kind of timeline object is needed.

Consequences:

- Deleting, merging, or re-detecting scenes never changes the media.
  Re-detecting never changes a timeline clip.
- Splitting and merging scenes, by hand or by sensitivity, splits and joins
  the timeline clips cut from them, so a clip keeps to its scenes' edges
  (see [Clips follow their scenes](#clips-follow-their-scenes)). Trimming a
  clip does not move the scene boundary in the browser.
- Scenes cost almost nothing to store: only the edits are saved.

## Detecting cuts

Detection runs once per asset, in the background at utility priority, one
asset at a time, so import is not blocked. Until it finishes the asset
appears in the browser with a progress indicator and, expanded, as a single
scene.

1. `FrameScorer` decodes the first video track and compares its frames at
   64x36 luma. H.264, HEVC, VP9 and AV1 frames are decoded whole and shrunk
   by the app, eight at once; the asset reader would shrink them one at a
   time, to the same bytes, at half the speed. Other codecs, such as
   ProRes, gain nothing and are shrunk by the reader. A 24-minute 1080p
   episode takes 35 to 48 s on an M2 Max.
2. For every frame it records the mean absolute luma difference from the
   previous frame, scaled to 0-255 (one byte per frame, first frame 0), with
   the frame's real presentation timestamp. It also records the **skip
   score**, the same difference from the frame two back (0 for the first
   two frames), which says whether the picture came back after one frame.
3. `SceneDetector` applies a threshold to those scores (see below).

Notes and limits:

- **Hard cuts** are detected reliably. **Dissolves, fades, and fast motion or
  flashes** are ambiguous, so sensitivity is adjustable and the scene list is
  always editable. A **one-frame flash** is not a cut: the changes into and
  out of it both rise to a cut, but its skip score (the frame after against
  the frame before) does not, so the shot goes on. A hard cut through one
  blended frame also changes twice in a row, but its skip score is large,
  so it stays a cut. The skip score is measured against one frame's usual
  change, so a flash during a camera move may still cut. A **two-frame
  flash**, the usual impact flash, is told the same way by the long skip
  score (the frame after it against the frame before it, across both);
  two frames of something else and then a new shot are still a cut. A
  flash of three frames or more is a cut.
- **Footage with no cuts** (a single static shot) yields one scene.
- **Variable frame rate** files use their real timestamps, not an assumed rate.
- A cut is a frame whose change **rises over the change around it** (the
  median of up to four frames on each side) by at least the threshold, and
  is a local peak. The median is of the frames that change at all (more
  than 3 of 255), when at least two nearby do: animation **held on twos
  or threes** changes only at each new drawing, and against all its
  frames the usual change was half a drawing's or none, so every drawing
  was a cut. A cut in held animation needs to stand out from its
  drawings' changes. A steady change, a fade or a camera move, never rises
  over itself, so it is not split at any sensitivity, and a track does not
  end in a cut just because the picture is still changing at its end. A
  hard cut during a camera move is measured against the move, so it needs
  to stand out from it.
- Cuts closer together than **0.4 seconds** are treated as one; the
  stronger wins. That minimum is between cuts, not a guarantee of every
  scene's length: a boundary near the start or end of the asset is kept,
  so the first and last scenes can be shorter.
- Threshold as a fraction of 255 is `0.4 * exp(ln(0.03 / 0.4) * s)` for a
  sensitivity `s` from 0 to 1, so each step of the slider feels even. The
  default, balanced (0.5), is about 0.11, roughly 28 out of 255.

Scores are saved with the project (see below) and recomputed when the
person chooses "Find Scenes Again", or when the asset's file changes.

**Scores describe the file the asset uses now**, because they find the
scenes and splits of the media being edited. They are not original
reference data: when a file is replaced its scores are retired and found
again from the new file, and the original's scores are not used to split
replacement media. (The reference pictures and metadata, which do describe
the original, are kept; see below.) Each saved score file has a record in
`provenance.json` next to it: the size and modification time of the file it
was computed from (the one the project accepted), the analysis settings, an
algorithm version, and a digest of the score file. A score is loaded only
when all of that still applies. A score with no record, as saved by an
earlier version, is not assumed to belong to the current file and is
computed again. The accepted stamp says which file the project means; the file on disk is
also looked at, before analysis and cache use and again before a result is
committed. If it differs from the accepted stamp the file was changed
outside the app: no current-file analysis is made, saved scores and beats
are not used, and the asset is listed in `AssetAnalysis.changedFiles` until
the change is accepted or the person asks to look again. A result is never
recorded under the old stamp for a file that has changed. (Size and
modification time are a heuristic: a change that keeps both escapes it.)
A retired score is deleted; if the file can't be deleted its
record is marked invalidated instead, so it is still rejected. If neither
can be done the retirement stays pending, is retried with the next write or
save, and is reported by `AssetAnalysis.invalidationFailures`; saving fails
rather than leave an outdated score that could come back. While it is
pending, a read of the package does not bring the score back into memory.
A new score for the asset replaces the pending retirement, so a later retry
can't delete it, and it is written only once any retirement of the old score
already under way has finished, so that delete can't land after the write;
the file is checked against the accepted stamp after that wait, last
before the score is kept. Opening another project carries out pending retirements in
the old package; reopening the same one keeps them pending.

### Three levels of sensitivity

1. **Project default**, balanced (0.5). Stored in `project.json` only when
   changed. There is no screen to change it yet.
2. **Per-asset override**, set from the media's context menu ("Cut
   Sensitivity..."), with "Use project default" to clear it.
3. **Per-selection region**, set with the scene splitter's Cut sensitivity
   slider for the scenes it shows.

### Adjusting sensitivity for a selection

One setting rarely fits a whole long-form file. A person can select **a range
of scenes, or a single scene** that did not cut enough (or cut too much), and
adjust the sensitivity for just that selection:

- While the scene splitter's slider is dragged, its strip shows the scenes
  the span would become, live. This is instant because detection saved its
  per-frame scores; the video is not decoded again. Nothing changes until
  the slider is let go, which applies it as one undo step. A change made
  without dragging (the keyboard, VoiceOver) applies at once.
- Only the time span covered by the selected scenes is re-evaluated. The
  region applies **strictly between** the span's two outer edges, so the cuts
  at the edges keep the sensitivity they had and every scene and boundary
  outside the span is left exactly as it was. (One known limit: if a newly
  found cut lands within 0.4 seconds of an outer edge and is stronger than the
  edge cut, the merge rule can drop the edge cut.)
- Boundaries inside the span that the person made by hand (`manual`) are
  always kept. Only automatic boundaries are replaced.
- Cuts the person had **ignored** inside the span become available again,
  because they are deliberately re-deciding that stretch. Ignored cuts
  outside the span stay ignored.
- The value is saved as a **sensitivity region** (a range and a value), so a
  later full re-detect does not overwrite it. Applying again over a span that
  fully covers older regions replaces them; later regions win where they
  overlap partially.
- Applying the slider to a single scene is how to split it further. Applying
  it to a range is how to merge over-split scenes (lower sensitivity) or
  find more cuts (higher sensitivity).

## What is saved for each asset

In `project.json`, per asset, only when non-empty (`sceneEdits`):

| Field | Meaning |
| --- | --- |
| `sensitivity` | The asset override. |
| `regions` | Sensitivity regions: id, start, end, value. |
| `manualCuts` | Cuts the person added or moved a boundary to. |
| `ignoredCuts` | Automatic cuts the person removed, so they don't return. |

plus `defaultSensitivity` for the project. Files without these fields load as
balanced with no edits, and untouched projects write the same bytes as
before.

In the package's `Reference/<asset id>/` folder:

| Item | Status |
| --- | --- |
| `signature.bin`: the per-frame change scores (magic `AMVS`, version 4, little endian: timescale, frame count, an Int64 time per frame, one score byte per frame, one skip score byte per frame, one long skip score byte per frame, then the empty stretches; about 11 bytes per frame). Version 3 has no long skip scores and versions 1 and 2 no skip scores; they still load; version 1 has no empty stretches. | Implemented. A damaged file, or one whose `provenance.json` record doesn't fit the current file, reads as "not analyzed" and is recomputed. |
| `original-signature.bin`: the scores of the **original** footage, same format as `signature.bin`, with its own record in `provenance.json` naming the original file. | Implemented. Set aside when the asset's first file is scored, kept through replacement and re-detecting, used only to align a replacement (see [media-replacement.md](media-replacement.md)), deleted by Forget Original, and never made from a replacement file. A record that is missing, or names a different file than the saved reference does, makes it unavailable. |
| `thumbs/<value>_<timescale>.jpg`: pictures of the original (256x144 JPEG, quality 0.7) at the first and last frame, just before and at each cut found at a loose sensitivity (strongest 600 cuts at most), and every 10 seconds. | Implemented. Captured once, after scoring, into a scratch folder that is renamed into place, so a `thumbs/` folder that exists is complete. |
| Dense frames near used ranges | Not implemented. The sync dialog will have to match by cuts and intervals. |
| `reference.json`: metadata snapshot of the original file (name and path, size and modification time, duration as a rational, frame rate, displayed size, codec, color tags, audio sample rate, capture time). | Implemented. Captured once, in the background, before scoring. A damaged file reads as "no reference". |
| `audio.bin`: audio envelope, 100 loudness values a second (magic `AMVE`, version 2, little endian: windows per second, start window, count, one byte per window; 0 is silence, 255 full scale). Version 1 is laid out the same, from sound read in a way that ran up to a quarter of a second late by the end of an episode. Absent for files without audio. | Implemented. A damaged file only loses the audio match. |
| Frame-luma signature | The change-score track in `signature.bin` serves as the picture signature, since cut times and picture activity are what two versions of a file share. There is no separate absolute-luma file. |

This data is **not part of the evictable render cache.** It can be the only
surviving record of an original file after the file is replaced, so it is never
deleted automatically. See [project-package.md](project-package.md).

Reference data is captured once per asset and never captured again: if the
file is replaced, the saved reference keeps describing the original. The
snapshot's size and modification time show whether the file at the saved
path is still the one described. A project saved before reference capture
existed gets its reference taken from whatever file is there when it is
next opened, so it describes that file, not necessarily the original.

New scores and reference data are written into the package as soon as
each is computed (New Project writes the package first, so there is
always somewhere to put them). A result waits for the next save only if
writing it fails. See [project-package.md](project-package.md).

## Replacement media: original time and the file's time

Scores are in the time of the file they were made from; scenes, cuts, hand
edits, sensitivity regions and trims are in the **original's** time. With
`offset = fileTime − originalTime` (the asset's alignment offset):

    originalTime = fileTime − offset        fileTime = originalTime + offset

`OriginalTimeMapping` holds these two conversions and everything uses it.
Detected cuts are moved into original time by subtracting the offset
(sensitivity regions and ignored cuts are read there too). A hand-placed
cut is snapped by adding the offset, finding the nearest real frame among
the file's actual timestamps (not a frame grid), and subtracting the offset
again, staying inside the scene it splits.

**The original's editing-time domain is kept.** It is `0..<originalDuration`
(kept when the asset is first replaced; unknown for assets replaced before
that, which are then limited by the file only). The scenes of a replaced
asset are made only over `[0, originalDuration) ∩ [−offset, fileDuration −
offset)`, and a clip's trim is one more intersection (`SceneCoverage.scenes(within:)`).
A longer replacement is not allowed to extend the domain: its extra
footage is ignored. A shorter one, or one that starts later or earlier,
leaves part of the original's time **uncovered**: no scene, frozen frame
or other stand-in is made, existing edits are not changed, and the browser
says which time has no footage (or that the file doesn't overlap the
original at all, in which case there are no scenes). Cuts outside the
usable stretch are dropped, never clamped into cuts at its ends.

## Empty stretches

An edit list can leave a stretch of a file with no footage: the second
before a late first picture, or a gap between two pieces. The reader fills
such a stretch with black samples of its own. They are not frames of the
file, and are identified from the track's edit list
(`AVAssetTrackSegment.isEmpty`, in the same time as the samples), never from
how a sample looks, so real black footage and real zero-length frames are
unaffected.

- Samples inside an empty stretch are skipped.
- The first real frame after an empty stretch, at the start or in the
  middle, begins again: it scores 0 and keeps its real presentation time
  (nothing is shifted to zero). **No change is scored across an empty
  stretch**, so a jump between the footage on its two sides is not a cut
  candidate; that is the whole gap-boundary behavior.
- The stretches are saved with the scores (`signature.bin` version 2 appends
  them; version 1 files load with none) and checked on load: ascending,
  apart, and holding no frame.
- They are not playable footage for scenes. `SceneCoverage` lists footage
  as separate stretches; a late start is leading uncovered time, and an
  empty stretch between two pieces of footage is an `internalGaps` entry,
  distinct from footage that merely ends early.

The scoring algorithm is now version 3. Scores of the file in use made by
an earlier version are made again: version 1 may hold a cut at the first
picture of a late file, and neither has the skip scores that keep a flash
from being a cut. The original's saved scores made by version 1 stay usable for
aligning a replacement: they can't be made again without the original, and
are never made from a replacement. Without skip scores, a flash in them reads
as a cut that a newly scored replacement does not have, and a version 1 file
may hold an extra cut at the first picture. Cut matching counts the cuts that
agree on one offset, so an unmatched cut on one side only lowers the
suggestion's confidence a little.

## Failures and retries

A stage that can't finish is recorded per asset and stage
(`AssetAnalysis.stageFailures`) as an `AnalysisFailure`: the stage, a kind,
the system's message, and the file it ran on. The kinds are a missing file,
permission denied, unsupported media (no suitable track, or a format that
can't be decoded), damaged media, a result that could not be saved into the
project (`persistenceFailures`, kept per result written, so the current and
original scores fail separately, and which doesn't stop the result from
being used), an interruption, and anything else. A file that is missing,
whether when the job starts or gone by the end of a stage, is not a
failure: the job stops, and the asset waits for its file and is tried again
when its file changes or `retryUnavailable` is called.

A failure belongs to the file it happened on, so it is dropped when the
asset's file changes (and, for beats, when the sound is gone). It is
otherwise kept, so a broken file isn't analyzed again on every change.
`retry(_:for:in:)` tries one stage of one asset again without resetting
anything else, and `retryFailures(for:in:)` all its failed stages; the
asset's context menu offers "Retry Failed Analysis". Retrying never
captures the original: for an asset whose original is forgotten or whose
file was replaced, retrying the reference or its pictures is refused and
the failure stays.

## In the browser

Implemented:

- In the browser a video is one clip, with detection's progress across
  it, until its scenes are found; then each scene is a clip of its own
  under the video's name, with its number and a filmstrip like any clip
  (see [browser.md](browser.md)). A hand-set boundary shows a small
  marker.
- Scenes can be multi-selected. **Add to Timeline** (context menu, or double
  click) places the selected scenes of an asset back to back, in source order
  with no gaps, at the playhead on the bottom video layer, by the rules for
  any clip added from the browser ([browser.md](browser.md#dragging)).
  Dragging selected scenes onto the
  timeline places them back to back too, from the drop time: dropped on a
  layer of the right kind they go onto it, and the clips after them move
  right to make room; dropped elsewhere they go on a new layer at the top.
- **Split Scenes...** (on scenes, or a video's menu) opens the scene
  splitter on them; see below. It replaces the former Preview and Adjust
  Cut Sensitivity sheets, which were the same task twice.
- **Merge with Previous Scene** (one scene) and **Merge Selected Scenes**
  (adjacent picks). Merging an automatic cut records it as ignored so it does
  not return when sensitivity changes; merging a manual cut deletes it.
- The per-asset **Cut Sensitivity...** sheet. It changes nothing until
  Apply, and warns before Apply when clips would be embedded (see below).
- **Find Scenes Again** discards the asset's scores and re-scores it. Edits
  are kept.
- **Don't Detect Scenes** turns finding the asset's cuts off: a search
  under way stops and its result is dropped, none is started again, and
  cuts already found aren't used, so the video is one clip in the browser
  (cuts made by hand still count where scenes are used). **Detect Scenes**
  turns it back on. It is saved on the asset (`skipsSceneDetection`) and,
  as an edit, undone like any other, which starts the search again.

All edits go through the project, so they are undoable and tracked as unsaved
changes like any other.

### The scene splitter

Implemented. A popover (`SceneSplitter`, `SceneSplitterView`) for
splitting and merging the scenes of one video, out of the browser's side
over the viewer, its arrow pointing at the browser (`EditorPopovers`). It
is drawn in the editor window itself (`WindowPopover`), not a window of
its own as an `NSPopover` is, so sharing the window's screen shows it. It
closes with its close button, Escape, or a press anywhere outside it and
the browser, which still does what it was aimed at. A click on a scene in
the browser, or on nothing there, closes it too; one on an episode's name
leaves it open and turns it to that episode, so one after another can be
gone through. The browser keeps
its place as scenes are split and merged: the scene worked on, or the first
clip in view when that one isn't, stays at the height it had
(`ClipsTabPlace`). The popover opens on what is picked in the browser.
Picking scenes shows the stretch from the first to the end
of the last; a video's own Split Scenes shows all of it. It stays on the
same stretch while scenes inside it are split and merged (the scenes shown
are those overlapping the stretch, so merging the first one with the scene
before it widens the view to include it).

The popover stands 680 by 600 points, smaller where the window has less
room. It is moved by its title and resized by its sides and corners, down
to 520 by 452, or with Option and the arrow keys, which move it, and Shift
too, which resizes it; VoiceOver has actions for both. It opens where it
was last put (`Preferences.sceneSplitterPlace`, `WindowPopoverPlace`),
without its arrow, held within a window that has become smaller. A
double-click on its title, or Reset Panel Layout, puts it back beside the
browser.

**In a window of its own** (`SceneSplitterWindow`), it can go to another
display: drag its title past the editor window's edge and it comes out
under the pointer, or use the button beside its close button (VoiceOver:
Open in Its Own Window). There it stays open while the editor is used, a
pick in the browser turning it to what is picked, and its keys are heard
while its window is the active one. It is over the editor, and over an
external display's picture on the same screen, while the app is active.
The button in its title bar puts it back in the editor. Where it is is kept
(`Preferences.sceneSplitterWindow`), so it opens there again, or over the
editor when that display is gone; Reset Panel Layout puts it back too.

The picture takes the room, fitted inside it, and the ruler and
strip run edge to edge along its bottom.

- **The picture** plays from the file with a player of its own, so the
  viewer, the browser's skimming and the timeline are left alone. The
  pointer over the popover is the popover's: the timeline and the viewer
  under it neither skim, scroll nor take a press
  (`WindowInputBlock.isCovered`). An external display in sync shows the
  popover's picture while it is open (`SplitterPicture`), but the
  timeline's while that plays or is skimmed.
- **What redraws.** What moves with the pointer (the skim line, the
  marker, whether Split can cut) is read only by small views of their own,
  so skimming doesn't rebuild the strip. Scene numbers are kept in a table
  made once per change of the scenes, and the scenes are worked out again
  only when the asset's edits or the default sensitivity change. Merge and
  edits of assets with no animated clips skip the check for clips to
  embed, which works the scenes out twice.
- **The ruler and strip** along the bottom: a ruler with the timeline's
  tick grouping, and a tall tick at each cut, over a filmstrip of the
  scenes shown. Each scene is a rounded tile of its own with a gap before
  the next, starting with its first frame, numbered as the browser numbers
  them, hand-set ones marked, picked ones outlined. Only what is on screen
  is drawn, so zooming in deep stays cheap, and the pictures are of frames
  on a grid of a power of two frames from each scene's start, so zooming
  reuses the ones already made rather than decoding new ones at each step.
- **The marker** is a yellow line: the frame clicked or stepped to. It is
  temporary, never saved. Moving the pointer over the strip **skims**: the
  picture follows the pointer from frame to frame (a thin white line,
  always on a frame, as the marker is) but the marker stays,
  and the picture goes back to it when the pointer leaves. Skimming goes
  on after a click: the strip hears the pointer through `TilePointer`, as
  the browser's strips do, not SwiftUI's hover, which can go quiet after a
  press. A click on the
  strip moves the marker there and picks that scene; dragging moves the
  marker; a click on the ruler moves the marker without picking. The frame
  buttons, the arrow keys and the cut jumps move the marker, and while
  playing it rides along, staying where play stops.
- **Zoom**: pinch the strip, use the slider or its buttons, or = and -.
  It zooms about the marker (the middle when the marker is off screen), as
  far as 24 points a frame, and the strip scrolls sideways; a marker
  stepped or played off screen is scrolled back into view.
- **Picking** works as in the browser: click, Shift-click for a run,
  Command-click to add or take away. Picks made in the browser come along
  when the popover follows them, and what is picked here is picked in the
  browser, which points it out (`SceneSplitter.lead`). What is picked is
  footage: split a scene and both halves stay picked, here and there, and
  undoing it picks the one again. **Merge** joins the picked scenes into one,
  and only when there are two or more side by side with no scene between
  them; otherwise it is off and the popover says why.
- **Split into new clip** starts a new scene, and so a new clip, at the
  frame the picture shows (the marker's, or the skimmed one when split
  with S while skimming), snapped to a real frame of the file.
- **Keys** while the popover is open and no text is being typed (the
  editor's own keys wait meanwhile, `KeyClaim`): ← and → move the marker a
  frame (ten with Shift), ↑ and ↓ to the previous or next cut, Return picks
  the marker's scene (Shift and Command as clicks), Space plays from
  the pointer when it is over the strip, or else from the marker, and
  pauses, S splits, M merges, ⌥F (or the button beside the time) keeps the
  frame shown as a [freeze frame](timeline.md#freeze-frames), = and - zoom, Escape closes, and Option with
  the arrows moves the popover. VoiceOver reads
  the strip as one adjustable element (a frame a step) with the picks,
  Split, Merge, the cut jumps and zoom as actions.
- **Sound** has its own switch, kept between sessions
  (`Preferences.sceneSplitterSound`), apart from the browser's Skim Audio:
  off, skimming and playing are silent.
- **Cut sensitivity** sets a sensitivity region over the stretch shown;
  see "Adjusting sensitivity for a selection" above.

Every change is made at once, as one undo step, and the timeline follows
it (next section). A change that would embed clips asks first, saying how
many; Cancel makes no change.

### Clips follow their scenes

Implemented (`EditingProject.followSceneCuts`, `SceneFollowing.swift`). An
edit of an asset's scenes made from the browser or the splitter is
compared before and after: scene starts that appear are added cuts, those
that go are removed cuts. Every clip showing that asset's picture, in every
timeline (nested ones included), follows. Sound detached into a clip of
its own is left whole: it has no picture edge to keep to.

- **An added cut** inside a clip splits it there, as the blade does. Effects
  and keyframes are in the clip's source time and both halves keep them,
  so nothing about how the clip plays changes. The split is on the
  timeline's frames: where the source's rate differs from the timeline's,
  the cut plays between two frames, and the clip is split at the first
  frame after it, both halves meeting at the moment the whole clip played
  there (so the new scene's first source frame can be passed over, as it
  was before). A backwards clip is split by the same rule: at the first
  frame whose picture is the scene before the cut, which it plays second;
  with matching rates that is the cut's own time.
- **Animation across an added cut.** If any keyframed value on the clip
  (anchor point, volume, pan, speed, or a control of one of its effects)
  has keyframes on both sides of the cut, splitting would leave one
  animation on two clips. Instead, after the person agrees, the clip is
  **embedded**: a new timeline like the one it is in (named for the media,
  "… Scenes") gets a plain copy of the clip, split at the cut; the clip
  keeps its ID, place, effects, keyframes, speed and transitions, now plays
  that timeline, and its keyframes move by its trim start into the new
  timeline's time. A later cut inside it splits the clips in the embedded
  timeline.
- **A removed cut** joins two clips that meet there: next to each other on
  the layer (within `Timeline.abutmentTolerance`) and on either side of the
  cut in the footage, or split on the first frame after it. Keyframed values that are the same on both stay as
  they are. Otherwise they are joined: the first clip's keyframes before
  its last frame, a **hold keyframe** on its last frame with its value
  there, a keyframe at the cut with the second clip's value there, then
  the second's later keyframes. At frame sampling this plays as the two
  clips did; where a joined stretch was eased, the re-anchored keyframes
  keep its ends but not its curve. Clips with a transition between them, or
  different effects, speed, motion blur, settings or direction stay apart,
  rather than lose any of that. Clips that play backwards join only when
  animated alike.

Limits: a clip placed whole before its scenes were found spans many scenes,
and so is split at each cut made in it later. Trimming a clip stops at
the edges of the scenes its first and last frames are in (see
docs/timeline.md, "Moving and trimming clips"); slipping and moving it
don't yet.

### Not implemented yet

- Rename a scene, and the optional name field.
- Moving a boundary by dragging, and splitting at the timeline playhead.
  (The model's `SceneEdits.moveCut` exists, but nothing on screen uses it.)
- Holding a timeline clip's slip and moves to its scenes' edges, so it
  can't reach into the next scene by accident (trimming already stops
  there, and clips follow splits and merges).
- The original whole file as a separate item next to its scenes. For
  now the video's heading has **Add Whole Clip to Timeline** in its menu,
  which adds it at the playhead as the scenes are added.
- A screen for the project default sensitivity.
- Dense reference frames near the ranges the project uses.

## How it fits the existing model

- The media asset (`MediaClip`) carries `sceneEdits`; the change scores live
  in `AssetAnalysis` at runtime and in `Reference/` on disk, outside the
  project model, so they never count as an edit and never enter undo.
- `TimelineClip` is unchanged: a source reference plus `trimStart`,
  `trimEnd`, and `startOffset`.
- Scene ranges are in the asset's own source time. If the file is later
  replaced and re-aligned, the alignment offset is applied at the asset
  level, so scenes and timeline clips stay valid without being edited. See
  [media-replacement.md](media-replacement.md).

## Decisions

- **Sensitivity** has three levels: a project-wide default (balanced), a
  per-asset override, and a per-selection region applying only to the
  selected scenes' span.
- **Dropping several scenes** places them back to back, in source order, on
  a single layer with no gaps.
- **Detection is picture-based** in the first version. Audio-based cut
  detection is deferred. (Audio is still used for sync alignment, see
  [media-replacement.md](media-replacement.md).)
- **Default sensitivity** is 0.5 (balanced). It is a starting point to tune
  against real footage.
- **Reference pictures** are 256x144 JPEGs, taken just before and at each
  cut, at both ends, and every 10 seconds (see the table above). Dense
  frames near used ranges are not built yet, and there is no setting for
  how many pictures to keep.

## Open questions

- Whether balanced (0.5) is the right default once real footage is tried.
