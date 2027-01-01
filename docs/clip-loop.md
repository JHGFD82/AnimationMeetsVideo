# Loop tool

Status: **built and tested on a Mac, but not yet tried by hand; not to
be released before it is**. Every step of [Building it](#building-it) is
done. What is known to be missing or untried is under
[Left to do](#left-to-do).
The rules under [Decided](#decided) and [Defaults](#defaults) are the
owner's.

A fifth timeline tool, **Loop (O)**, after Retime in the toolbar. It
repeats the part of a clip that is used in the timeline, so a clip of 10
frames can last as long as masks and effects need. The result is one
clip, not a row of copies: one effect stack, one set of keyframes.

This isn't the **loop region** ([loop-region.md](loop-region.md), C),
which is a stretch of a timeline that playback repeats, nor the
**Looper** effect, which repeats keyframes. In the app the words are
*loop region* for the first and *looped clip* for this; one time round is
an **iteration** and the place two iterations meet is a **loop point**.
The tool's glyph must differ from `Design.Symbol.loop` ("repeat"), which
the region has: `infinity`.

## Decided

The examples are a clip of 10 frames looped 4 times, 40 frames long.

| Action | What happens |
| --- | --- |
| **Loop tool, a clip's edge** | The clip gets longer or shorter by repeating what it plays. Either edge. |
| **Loop tool, a loop point** | Every iteration takes the new length and **the clip keeps its own**. At 12 frames each, the 40 frames hold 3 iterations and a third. |
| **Retime tool, an edge** | Every iteration changes speed alike and their number stays. The dragged edge follows the pointer by one iteration's change, and the rest comes out at the **opposite end**: the right edge dragged 2 frames right gives iterations of 12, a clip of 48, and a start 6 frames earlier. |
| **Retime reaches another clip** | It stops there, at either end, as at the timeline's start. The number of iterations never changes. |
| **Arrow tool, an edge, either way** | The iteration at that edge breaks off as an ordinary clip and is trimmed alone; the rest stays looped. Dragged inward it stops at that iteration's minimum length. |
| **Blade** | Two looped clips with the same in and out points. Every frame shows what it did, so the second can begin partway through an iteration. |
| **Keyframes on masks, effects, volume, pan and anchor** | Run across the whole loop. Those already there play once, in the first iteration, and hold. |
| **Speed keyframes** | Repeat in every iteration, being part of how the footage plays, so all iterations last the same. |
| **Linked sound** | Repeats with the picture; muted or detached as usual. |

One consequence: since any Arrow drag on an edge breaks an iteration
off, a looped clip is shortened, still looped, with the Loop tool.

## Defaults

Chosen while writing this, and accepted by the owner.

- **Partial iterations.** The Loop tool stops on any frame, not only
  after a whole iteration, and iteration ends are snap targets.
- **Which end of the footage a loop point moves.** The out point (the in
  point of a backwards clip). To change where iterations begin, slip it
  with the Trim tool.
- **Extending to the left** continues the pattern backwards, so the
  first iteration may be partial and nothing already there changes.
- **Limits of an iteration.** At least one timeline frame; at most the
  footage there is, kept to its scene as a trim is. The edge turns red
  there. A loop point can't pass the clip's end.
- **Whole frames.** An iteration is a whole number of timeline frames,
  so each one begins on a frame and all look alike.
- **Breaking off.** The piece keeps a copy of the effects, moved so that
  every frame looks as it did, and the transition at that edge. If it was
  partial, extending it reveals the footage that follows. If one
  iteration is left behind, that is an ordinary clip again. If the
  footage has run out, so the edge can't move, nothing breaks off.
- **Retime with a partial iteration at the dragged edge.** The loop
  point that stays put is at least one whole iteration from the pointer,
  so a sliver can't make the speed leap.
- **A slip** moves the in and out points of all iterations together.
  Keyframes stay where they are on the timeline, unlike an ordinary
  clip's, which go with the footage. The Trim tool's ripple and roll
  refuse a looped clip's edges, which are the Loop tool's.
- **Moving, copying, color, on and off** treat it as one clip.
- **Transitions** at its ends play on into further iterations, so a
  looped clip always has spare footage.
- **Freeze Frame** keeps the frame showing, in any iteration.
- **Undoing a loop.** The clip's menu has **Break Apart Loop** (each
  iteration a clip) and **Remove Loop** (the first iteration alone).
- **Nested timelines, patterns and animated pictures** can be looped.
  For the last two this repeats the part in use; After Its End goes on
  deciding what is past the source's own end.
- **Stills, shapes, text and adjustment clips** have nothing to repeat:
  the Loop tool trims them.
- **Motion Designer** refuses a looped clip, saying to break it apart.
  Its time map has one source time for each moment, going one way.
- **Music layers** refuse the Loop tool. Music that follows from one
  timeline to another assumes a song plays straight through. Sound on
  ordinary layers can be looped.
- **Scene edits.** A cut added or removed inside the looped footage
  leaves the clip alone.

## How it works

### The model

Animated pictures and patterns already do most of this. `SourceFold`
(`Model/AfterItsEnd.swift`) lets a clip's source time run on without end
and says which moment of the source each part shows, so trims, keyframes
and transitions need no special case. A looped clip is the same, with a
stretch chosen by the person in place of the whole source:

```swift
/// The part of its source a clip repeats, in its source time.
struct ClipLoop: Equatable { var start: CMTime; var length: CMTime }
// TimelineClip
var loop: ClipLoop?
```

`trimStart` and `trimEnd` run on past the stretch. Looping 0–10 four
times gives a trim of 0–40 and a loop of 0–10. This makes the decisions
above fall out:

- Keyframes, kept in source time, run across the loop.
- The Blade changes nothing but trims (`splitClip`).
- The Loop tool on an edge is a trim, unbounded by the footage.
- Slip moves `loop.start` and the trims by the same amount. Keyframes
  stay with the footage under a slip today; here they should stay with
  the clip, so they shift too.

Changes to `SourceFold` (built, with `ClipLoop` in `Model/ClipLoop.swift`):

- `loopStart`: rounds are counted from it, not from zero.
- `ownEnd`, a fold inside a fold: the clip's loop first, then the
  animated picture's or pattern's own.
- `sourceFold(of:)` answers for any clip with a loop. What asked it for
  After Its End asks `afterItsEnd` instead, nil for a looped clip of
  footage that just ends. The scene's limits (`sceneFootage`) apply to
  the loop's stretch, as one iteration by itself.
- `TimelineClip.playedRange`, the footage a clip plays, is for what
  goes by footage; its trims are only the clip's own time.

### Speed

At a steady speed nothing changes. Speed keyframes (built) are kept in
the part of the source repeated, where the clip's other keyframes run on
past it, and are read there for every iteration (`speedTime`).
`speed(atSource:)`, `timelineLength(ofSource:to:)` and
`sourceTime(atTimelineTime:)` (`Model/ClipTiming.swift`) take the loop
into account: whole iterations times one iteration's integral, plus the
part (`LoopedRamp`). One iteration's is rounded to the 1/240000 s its
ends are placed on, or the error would add up over hundreds of them.
`SpeedIntegral` itself stays as it is.

What reads `time.speed.keyframes` directly repeats them:

- `retimedEdges`, the pieces an export and the viewer play, end one at
  each step and each loop point. Backwards, a piece ended partway through
  a frame still shows the moment at that frame's end (`shownSourceTime`),
  not at its own, which would be the wrong side of the loop point. `roundPieces` gives a nested timeline's
  rounds the loop to read their speed by.
- `RetimeMark.marks`, the speeds along the bar, and the waveform's
  anchors. A loop point where the speed jumps is a mark, with no arrow
  over it. Past 200 iterations only the first is marked.
- The effects panel's Speed row steps through them in every iteration.
  Its lane, and the speed's graph, show one iteration as an ordinary
  clip, the first played whole (`shownIteration`), and take the playhead
  to be in it wherever in the loop it is. An edit there is to them all.

A speed typed, picked or pasted (`editTime`, `loopedClip(_:taking:in:)`)
keeps the number of iterations and makes each a whole number of frames.

### Edits

In a new `Model/ClipLooping.swift`, each as a `resolved…` function that
the drag previews and a mutating one that commits, as `ClipRetiming` has:

- `resolvedLoopEdge(of:in:layer:edge:to:)` and `loopClip` (built): extend
  or shorten, looping the clip if it isn't yet. Shortened to within one
  iteration it is an ordinary clip again, its keyframes moved with its
  trims onto that iteration's footage.
- **A loop of one frame is a freeze frame** (built): when a drag with the
  Loop tool, or VoiceOver's, leaves the iteration one frame long, the
  clip becomes a [freeze frame](timeline.md#freeze-frames) of it as the
  mouse is let go, where it was and as long, with its effects and their
  keyframes. The still is in Assets under Freeze Frames, and is used again
  for the same frame. It is an undo step of its own, "Turn Loop into
  Freeze Frame", so one undo gives the loop back. A length typed in the
  effects panel leaves it a loop (`loopsOneFrame`, `freezeLoop`).
- `refusal(of:for:on:)` (built): why a tool can't do its edit to a clip,
  shown as a note: the Loop tool on a Music layer.
- `resolvedLoopPoint(of:in:layer:index:to:)` (built): the length is the
  pointer's distance from where the first iteration begins
  (`firstIterationStart`, before the clip when that one is partial),
  divided by `index`, to the nearest frame, so a later point can land a
  little off the pointer. `resolvedIteration(…lasting:)` and
  `setIteration` give the clip that length: it starts and lasts as it
  did, and keyframes stay where they are on the timeline. With one
  iteration left it is an ordinary clip.
- `resolvedLoopTrim(of:in:layer:edge:to:pieceID:)` and `trimLoop` (built,
  `Model/ClipLoopBreaking.swift`): splits at the loop point nearest the
  edge and trims the piece beside the rest, as `resolvedTrimStart` and
  `resolvedTrimEnd` do any clip. The rest keeps the clip's ID, so the
  selection and an open Mask Designer stay on the loop. `trimClipStart`
  and `trimClipEnd` come here for a looped clip, so a script's trims break
  an iteration off too. An edge dragged on a cut with a transition over it
  (a roll) lengthens or shortens the loop instead.
- `slippedLoop` (built), from `resolvedSlip`: `loop.start`, the trims and
  the keyframes move together, up to the ends of the footage.
- `splitClip` (built) makes a half that is within one iteration an
  ordinary clip.
- `resolvedLoopRetime` (built, `Model/ClipLoopRetiming.swift`), from
  `resolvedRetime`: `ClipRetime` works out the speed of one iteration of
  each whole number of frames, and the length whose dragged edge is
  nearest the pointer is found by halving. `startOffset` moves so the
  chosen loop point stays put. Unlike an ordinary retime both ends move,
  so both neighbours bound it. With speed keyframes it changes the
  stretch by the dragged edge, as on any clip, in every iteration.
  Everything kept in source time stays on its footage, in its iteration
  (`takingIteration`).
- `breakApartLoop` (built): up to 500 clips of one; past that it says why
  not. `removeLoop` (built) keeps the first iteration played whole, where
  it plays.

Transitions joining a looped clip to another play on into its next
iteration, or back into the one before, for two seconds at most.

### Playing and drawing

- **Media** (`mediaPlacement`, `retimedPlacement`): already cut into
  pieces by `folded(by:)`, sound included. Copies, rendered frames and
  the scrub cache follow the fold.
- **Nested timelines** (built): `flattenNested` takes a looped one in
  rounds, as it does a pattern, each placed by a level of `NestedTime`
  and all sharing the tracks of the first. The clips of every round after
  the first count toward `NestingLimit.mostRepeatedClips`.
- **Main's Music layers** shown in a looped nested timeline lie as its
  first iteration has them.
- **Footage used** (built): `playedRange` in place of the raw trims
  wherever they were taken for file times: `ViewerCopies`,
  `FootageProcessing`, `ItemUses`, `TimelineTree`, Reveal in Browser and
  the names of undo steps. Beat markers, Audio Keys and the Waveform
  effect follow the loop too.
- **Subject Mask** mattes are by source frame, so one iteration's are
  made and reused. A Combined Mask drawn over the loop is by clip time.
- **Filmstrip**: `ClipThumbnails.restarts` already marks each restart.
  The **waveform** (built) has two anchors at each loop point, one for
  either side, and a bar over one reads both sides
  (`WaveformFileTimes.ranges`).

### Interface

- `TimelineTool.loop` (built): name, glyph, help, O. O is free in the
  timeline; in the browser it sets the out point, only while that has
  the focus.
- Clip block (built): edges as with Retime, which snap to where an
  iteration ends as well, plus a handle on each loop point
  (`ClipBlockLoopPoints.swift`), drawn under the Loop tool only and left
  out where iterations are narrower than `nearestRestarts`. The drag
  previews every iteration, and the readout gives the iteration's length
  and the number.
- A looped clip shows the glyph and "×4" at the end of its name line,
  with any tool (built). A part is said to a tenth, "×3.3".
- **Keyboard and VoiceOver**, as [accessibility.md](accessibility.md)
  asks for every drag: with the Loop tool `,` and `.` move the end a
  frame and `⌥,` `⌥.` the start, ten with Shift (built). The Time rows
  of the effects panel have **Iteration**, its length in frames, the
  path for loop points (built). The clip
  has actions for an iteration more or fewer, a frame at either end, and
  a frame longer or shorter each, trims, Break Apart and Remove (built).
- The shortcuts window, `accessibility.md` and `timeline.md` list it.

### Saving and scripts

`loop: { start, length }` on a clip in the project file, absent without
one. Loading refuses unknown keys, so an older version of the app
refuses a project with a looped clip rather than play it wrong. Scripts
get a read-only `loop` with the same two (built, `ProjectBridge.readClip`);
`source_time` and `timeline_time` run on past the part repeated, as the
trims do ([python-scripting.md](python-scripting.md#the-amv-module)).

## Building it

Each step leaves the app working and is tested by itself.

1. **The fold** (built). `ClipLoop`,
   `SourceFold`'s `loopStart` and `ownEnd`, saving and loading, the
   callers read one by one (`ClipLoopTests`).
2. **Playing it** (built). Media, nested
   timelines, sound, copies and footage in use. `LoopedClipTests` has the
   viewer's frames and the sound, `LoopedFrameIdentityTests` an export's;
   `FrameIdentityTests` and `CopiesAgainstFilesTests` have looped cases.
3. **The Loop tool on an edge** (built), with the
   badge, the marks, the waveform, keys and VoiceOver. This much already
   solves the 10-frame clip. `ClipLoopingTests`, `LoopToolEventTests`,
   `ClipWaveformTimesTests`, and `loopedClips` in `UISnapshots`.
4. **Loop points** (built), and Iteration in the
   Time rows. `ClipLoopingTests`, `LoopPointHandleTests`,
   `LoopToolEventTests`, and `loopedClipEffectsPanel` in `UISnapshots`.
5. **The other tools** (built): the Arrow's
   breaking off, Slip, Freeze Frame, Break Apart, Remove, and the Motion
   Designer's refusal. `ClipLoopBreakingTests`, `LoopToolEventTests`. The
   inspector's Trim fields stay off for a looped clip.
6. **Retime** at a steady speed, and repeated speed keyframes (built).
   `ClipLoopRetimingTests`, `RetimedPiecesTests`,
   `RetimeMarkTests`, `ClipWaveformTimesTests`, `LoopToolEventTests`, and
   `loopedRampEffectsPanel` in `UISnapshots`.
7. **Documents and scripts** (done): this one's status, `timeline.md`, `accessibility.md`,
   `python-scripting.md`, `project-package.md`, and `clip.loop` in `amv`.
   `ProjectBridgeTests`, and `test_helper.py`.

Steps 3 to 5 can't ship apart: a looped clip meets the other tools as
soon as it exists.

### Tests

- `ClipLoopingTests`: every row of [Decided](#decided) with its numbers,
  mirrored at the other edge and on a backwards clip, and against a
  neighbour and zero.
- For the Blade and breaking off: every timeline frame shows the same
  source frame, with the same effect values, before and after.
- `LoopToolEventTests`, declared in `EventSuites`: edges, loop points,
  Escape, two clips meeting.
- `UISnapshots`: whole, partial, narrow and retimed loops.
- `CopiesAgainstFilesTests` and `RetimedRangeStallProbe` with loops of a
  few frames, as many short reads of sped-up sound have stalled (F145).

### Left to do

- Try it by hand in the app. On 2026-12-24 the whole suite passed on a
  Mac, and by themselves the frame identity suites, `LoopToolEventTests`,
  `BackwardsTrimEventTests` and `ClipBlockInteractionTests`.
- Run what that left out: the other event suites, the looped cases of
  `UISnapshots`, looked at, and `CopiesAgainstFilesTests` with
  `COPIES_IN_VIEWER=1`.
- Test the picture of a backwards clip with a hold keyframe's step inside
  a frame. It is read as at a loop point, but only where its pieces end is
  tested (`RetimedPiecesTests`).
- Blend at the end of an iteration that spans an animated picture's own
  restart mixes in the picture's next frame, not the iteration's first
  (`SourceFold.forSourceTimes`).
- Main's Music layers, shown in a looped nested timeline, lie as its
  first iteration has them.
- Measure very long loops, and look at an Arrow drag's two blocks on
  screen (both under [Risks](#risks)).

### Risks

- **Trims read as file times.** They are used in about 60 files. One
  missed shows the wrong frame or copies footage that isn't there. Step 1
  read them, and steps 3 and 5 the waveform, Slip, the inspector's trims
  and the Motion Designer.
- **Very short loops.** A thousand iterations are a thousand pieces of a
  composition. `LoadLimitsProbe` has a `loops` case to measure with; the
  number may need a limit.
- **Arrow drags making two clips** show two blocks: the clip's own draws
  the rest, and a second one inside it, which takes no clicks, the piece
  (`ClipBlockView.brokenOff`). It is still to be looked at on screen.
