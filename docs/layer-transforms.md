# Layer transforms and keyframes

Status: **replaced** by [effects.md](effects.md), except for keyframes.
Layers no longer have a transform: position, scale, rotation and opacity
are the controls of the Transform effect on a clip, every visual clip has
an anchor point, and the timeline's property rows and the inspector's
transform section (P, S, R and T) are gone. What this document says about
**keyframes, eases, the graph editor and arithmetic in numeric fields** is
built and current, and applies to effect controls, the anchor point,
speed, volume and pan. [Not implemented yet](#not-implemented-yet) is the list
of keyframe work still open. The sections marked **History** (Properties,
In the timeline, In the inspector, Rendering and Saving) describe how the
removed layer transform worked and are kept for reference only.

## Properties

**History.** This section describes the removed layer transform. The
Transform effect and the anchor point that replaced it are in
[effects.md](effects.md#transform).

Every layer that draws pictures (a layer holding video or a nested
timeline) has a `LayerTransform`. Audio-only layers have none and show no
controls. The properties follow After Effects:

| Property | Shown as | Default | Notes |
| --- | --- | --- | --- |
| Position | x, y in timeline pixels, origin at the frame's top-left, y down | the frame's center | Where the layer's center is drawn. |
| Scale | x %, y % | 100, 100 | 100% is the size the content is fitted to (aspect-fit into the timeline frame, as before). Negative flips. Linked by default: changing one axis scales the other in proportion. The link button turns that off. |
| Rotation | degrees | 0 | Clockwise. Values past 360 are kept, so 0 → 720 keyframes spin twice. |
| Opacity | % | 100 | Clamped to 0–100. |

The layer scales and turns about the center of its timeline's frame. Fitted
content is centered in the frame, so this is also the content's own center.
There was no anchor point (clips have one now).

Transforms belong to the **layer**, not to individual clips, so every clip
on the layer moves together, and keyframe times are in the **timeline's
time**. Moving or trimming a clip doesn't move the keyframes (unlike After
Effects, where a layer is one clip and its keyframes travel with it).

### Only 2D for now

This still holds for the Transform effect: position and scale are 2D and
rotation is about the z axis only. 3D (z position, x/y rotation,
orientation, a camera) is planned apart from it, in
[3d-scenes.md](3d-scenes.md).

## Keyframes

Each property is an `AnimatedValue`: either a single value, or a list of
keyframes (time, value, and how the value arrives and leaves). A layer's
volume (see [audio.md](audio.md)) is keyframed the same way.

- Before its first keyframe a property holds the first keyframe's value,
  after its last it holds the last one's, and in between it blends,
  linearly unless either keyframe is eased (see [Easing](#easing)). After
  a held keyframe it keeps that keyframe's value until the next one.
- A property has at most one keyframe per time. Keyframes are identified by
  their time, which is snapped to the timeline's frames (exactly, so 23.976
  fps keyframes land on 1001/24000 s steps). Editing a value with the
  playhead on a keyframe changes that keyframe.
- **Stopwatch.** Clicking it turns animation on, adding a keyframe at the
  playhead with the current value. Clicking it again turns animation off and
  keeps the value that was showing at the playhead.
- While a property is animated, typing a value adds or updates a keyframe at
  the playhead. While it isn't, typing sets the single value.
- Next to an animated property are ◀ ◆ ▶: go to the previous keyframe,
  add or remove a keyframe at the playhead (filled when there is one), go to
  the next keyframe.
- Removing the last keyframe leaves the property set to that keyframe's
  value, not animated.

### Easing

Each side of a keyframe may have an ease (`KeyframeEase`), as After
Effects' temporal ease: a bezier handle reaching some share of the way to
the neighboring keyframe (its **influence**) at some **speed** relative to
a steady blend (0 stops at the keyframe, 1 is steady, more overshoots).
Between two keyframes the value follows a cubic bezier, time across and
progress up, whose inner control points are the first keyframe's outgoing
handle and the second's incoming one. A side with no ease is linear: its
handle sits on the straight line a third of the way along, so two linear
sides blend steadily, as before. All components of a value (position's x
and y) share the keyframe's ease.

Presets, named as on transitions:

| Preset | Key | Sets |
| --- | --- | --- |
| Linear | | Both sides linear |
| Ease In | Shift-F9 | The incoming side to Easy Ease (slows into the keyframe); the other side stays |
| Ease Out | Cmd-Shift-F9 | The outgoing side (leaves the keyframe slowly) |
| Easy Ease | F9 | Both sides: speed 0, 33% influence |
| Hold | Ctrl-Option-H | Keeps the value until the next keyframe, then jumps (see [hold keyframes](motion-designer.md#hold-keyframes)) |

Under them in the same menus, **Ease Templates…** opens steeper curves and
ones that overshoot, each shown moving
([ease-templates.md](ease-templates.md)).

They're in each keyframe's right-click menu in the effects panel's lanes
and the timeline's volume rows, and in the graph editor. The F9 keys ease
the keyframes at the playhead: with the effects panel open, those of the
selected clip, and those on any volume row that is showing, under the
selected clip's layer or under every layer when nothing is selected (on
a laptop keyboard, with Fn unless the function keys are set to act as
standard keys). Setting a keyframe's value or retiming it keeps its eases.

The shape of an ease is set by dragging its handle in the parameter's
graph editor (see [Graph editor](#graph-editor)).

### Graph editor

Each animated property has a graph button (a small chart) after its
keyframe buttons, in the effects panel, on the timeline's volume rows
and in the inspector's Layer sound rows. It opens that parameter's graph
editor in a floating **HUD panel** of its own, titled with the clip, the
effect and the control ("Beach · Transform · Position"), the clip alone
before a clip's anchor point, speed, volume or pan ("Beach · Speed"), or
the layer before a layer's volume or pan ("Music 1 · Volume"), so
several can be open side by side: one per parameter, and pressing the
button again brings the existing panel forward (`KeyframeGraphHUDs`).
Panels move only by their title bar, so every drag inside goes to the
graph, and the first click on one goes to the graph too. They float over
the window, hide while the app is in the background,
follow renames and close when their layer is deleted or the editor goes
away.

The panel is a value graph (`KeyframeGraphView`): time across in the
parameter's own time (a clip's source time, so its keyframes stay put
when the clip moves, or the timeline's for a layer's volume and pan),
labelled with the timeline's timecode, with the clip's ends marked; the
value up as the editor shows it; one line per component (position's X in
red and Y in green, a single property in yellow); and each keyframe a
mark on each line, pinched where eased. The playhead is drawn in red at
the moment of the parameter's time it plays, and follows the player while
it plays. **Space** plays and pauses in a graph's panel, as in the main
window, and **⌘Z** and **⇧⌘Z** undo and redo the editor's steps, the
panel sharing its window's undo (as the external display's window
does).

Under the time row, the **loop bar** holds the timeline's loop region,
the same one as the timeline's and every other window's
([loop-region.md](loop-region.md)): drag across it to draw one, drag
its edges or middle to resize or move it (snapping, with the timeline's
snapping on, to clip and section edges, the playhead and the graph's
keyframes), click it to select it and Delete to delete it. Over a
clip's parameter it follows the clip's source time, as the time row
does, and stays within the clip. The loop button beside Skimming shows
or hides it (the timeline's loop row too; hidden, the loop is off), and
**C** turns the loop on or off, with no region making one over the
clip; **[** and **]** move its start or end to the playhead, and with
the region selected, **Escape** lets go of it.

**Skimming** is on unless turned off: as the pointer moves over the plot,
the viewer shows the frame under it (on a frame of the timeline), without
moving the playhead, as the timeline's skimming does, grains of sound
included; it goes back to the playhead when the pointer leaves the plot or
a drag begins. The skim button (the timeline's glyph) in the graph's top
row turns it on and off for every graph editor, and the choice is kept
between launches (`KeyframeGraphHUDs.skims`); a linked panel has it once,
in its top row.

A **time row** runs along the top of the plot (`GraphTimeRow`), a ruler
in the timeline's timecode lined up with the plot, with the playhead's
head on it. Clicking or dragging along it moves the playhead to the frame
under the pointer, so the playhead can be moved from the panel with
skimming off, where a drag on the plot would draw a lasso. Once clicked,
← and → move the playhead a frame (ten with Shift), and VoiceOver adjusts
it a frame at a time. A linked panel has one, over its top graph. The
ruler and graph remain available with zero or one keyframe; **Add
keyframe at playhead** in the toolbar starts or extends the animation.

On a clip's parameter the time row has the clip's own frames between
brackets, and the frame after them, the next clip's first, is shaded there
and down the plot, as in the effects panel's lanes (`ClipSpanMarks`): on
the right, or on the left for a clip played backwards.

- **Click a keyframe** to select it. The handles of its eased sides
  appear, drawn against the component that changes most over that
  segment. A linear side has no handle.
- **Pick several** as in the timeline (see
  [timeline.md](timeline.md#selecting-several-clips)): **Command-click**
  adds a keyframe or takes it out, **Shift-click** picks the keyframes
  from the one last clicked, in time, and **dragging in empty space**
  draws a lasso round the points to pick (with Shift or Command, adding to
  what is picked). Held at an edge of the plot it scrolls through time,
  and up or down while there are keyframes past that edge, taking its
  start along (`EdgeStepper`). **⌘A** picks every keyframe, and **Escape**, when no
  drag is going on, picks none. Handles show only with one keyframe
  picked. What a keyframe is dragged, nudged, eased or deleted with
  applies to every keyframe picked.
- **Drag a handle** to shape that side's ease: across sets its influence,
  up and down its speed. A handle can't leave its segment in time; it can
  overshoot in value. Over a segment whose value doesn't change only its
  influence can be set, since the curve is flat whatever the speed.
- **The two handles stay in line.** While one is dragged, the keyframe's
  other handle (if that side is eased) swings to stay on one straight line
  through the keyframe with it, keeping its own length on screen. Hold
  **Option** to move the dragged handle alone; letting go of Option
  mid-drag brings the other back into line.
- **Drag a handle onto its keyframe** (within 6 points) and it goes: that
  side turns linear and the keyframe is eased on one side only. Dragged
  back out before letting go, it returns.
- **Option-drag a keyframe** to pull a handle out of a linear side: drag
  right for the outgoing side, left for the incoming one. It moves alone.
- **Option-click a keyframe** to switch it between linear and bezier: a
  linear one gets Easy Ease on both sides, and one with either side eased
  goes linear (`AnimatedValue.toggleBezier`).
- **Drag a keyframe** to move it in time (on frames, never past a
  neighbor) and in that component's value, with every other keyframe
  picked: as far in time (never past a keyframe not picked) and as far
  in that component's value (`AnimatedValue.moveKeyframes`,
  `shiftRange`). A plain press on a keyframe not picked picks it alone
  first; one already picked keeps the rest. Shift keeps the drag to
  whichever direction it has moved most once it has gone four points,
  for the rest of the drag. A keyframe or handle moves only once the drag
  has gone two points, so a click selects without editing. Held at the
  left or right edge, a keyframe goes on with the graph as it scrolls.
  **Escape**
  cancels a drag, leaving the keyframes as they were.
- Where a handle and its keyframe are both in reach (8 points), the
  keyframe takes the click unless the handle is more than 2 points
  nearer. Over the graph, a white ring marks what a click would take and
  the pointer is a hand; over empty plot it is a crosshair.
- **Click elsewhere** to move the playhead there and pick nothing (with
  Shift or Command, the keyframes picked stay). Dragging there draws a
  lasso rather than scrubbing.
  **Double-click** to add a keyframe there, or select the one already
  there; a double-click never deletes.
- **Keys**, once the graph has been clicked: ← and → move the selected
  keyframes a frame (ten with Shift), as a drag would; ↑ and ↓ move their
  first shown component's value a point on screen (ten with Shift);
  **Delete** deletes the selected keyframes, or the one at the playhead.
- The **Ease menu** in the selection row acts on the selected keyframes, or
  else the one at the playhead. The right-click menu (with **Delete
  Keyframe**) acts on the keyframe under the pointer, with the others
  picked when it is one of them, or else the same; with no keyframe to act
  on it offers **Add Keyframe at Playhead**.
- **Templates…** opens the ease templates
  ([ease-templates.md](ease-templates.md)) for the same keyframes.
- **Handles…**, for a single keyframe, opens each side's reach slider and
  speed field. These are the keyboard's and VoiceOver's way to shape a
  custom ease. A side can be added or removed with its checkbox; each
  side changes independently. A held stretch or a missing neighbor has
  no handle. Speed is a percent of the steady speed between keyframes,
  from -1000% to 1000%; reach is from 1% to 100% of the stretch.

The graph starts fitted to the keyframes, their curves and their handles
(`KeyframeGraphLayout`), and keeps its scale while a drag is in progress,
so nothing moves under the pointer. How it is zoomed and scrolled is the
panel's `KeyframeGraphViewport`:

- **Zoom sliders** along the bottom of the graph, values then time, with
  Fit Clip and Fit Keyframes after them: the same `ZoomSlider` the timeline's header and
  the other timelines use (see "Zoom controls" in timeline.md). Each is
  even in ratio, so a step does as much zoomed far out as far in. Time
  zooms about the playhead while it is in view, no further out than the
  clip and its keyframes, some of which may be outside it (padded 4% so
  points at its ends show;
  [keyframing-effects.md](keyframing-effects.md#past-the-clips-ends)), and
  no closer than four
  frames; values zoom about the middle from a quarter of the fitted range
  to a thousandth. A pinch past either limit stretches the plot, which
  springs back when it lets go (the shared zoom edge, see timeline.md).
  The Tape Scrubber's dial, which these used to be drawn as, is now the
  main timeline's alone.
- **Pinch** zooms time about where the pinch started, or values with
  Option, chosen as the pinch starts. **Scrolling** moves the view:
  across in time, inside the clip, and up and down in value. A trackpad
  swipe moves only the way it first moved most, through its momentum,
  so a diagonal swipe through time doesn't drift the values; a mouse
  wheel moves both ways.
- **Components.** With more than one, each has a chip in the toolbar (its
  color, name and value) that shows or hides its line and points; at
  least one stays shown, and hidden ones leave the fit. **Separate
  Scales** draws each on a scale of its own, fitted to it, so a small
  move in one isn't flattened by a large one in another; the value axis
  is then labelled for the first shown component, in its color. A drag is drawn as it goes and saved
when it ends, as one undo step; in-between states don't rebuild the
player. After release the graph keeps drawing the drag's result until the
project has it, so the old curve never shows for a frame.

### Linking graph editors

Graphs of one timeline can be linked into one panel, stacked over one
shared stretch of the timeline (`KeyframeGraphLink`), to time one layer's
curve against another's. The link button at the end of a graph's
toolbar lists the other open graphs of its timeline; choosing one moves
its graphs into this panel, under its own, and closes theirs. The panel
grows by them, its top staying put. **Unlink** takes a graph back out
into a panel of its own.

The shared time is kept in timeline seconds and each graph maps it into
its own time, so the same moment lines up down the panel; for a clip
whose speed ramps only the ends match exactly. A zoom, scroll or pinch
of time in any graph moves them all; values stay each graph's own.

A linked panel isn't the graphs' panels stacked: what they would repeat
it shows once.

- **One selection row** along the top, with Ease, Handles and the link
  button. It acts on the graph last clicked (the top one until another
  is), named in front
  of its keyframe's time, as a single graph's presets do on its own.
  Each graph's name, at the start of its row, is in full tone while the
  presets act on it; clicking the name picks it too.
- **Each graph's row** has its name, its values at the playhead and
  Separate Scales, its value zoom slider, and Unlink.
- **One time slider** under all the graphs, with **Fit**. Fit fits the
  time to every graph's keyframes, outside their clips too, and each graph's values to its own.

## In the timeline

**History.** The property rows and the P, S, R and T keys below were
removed with the layer transform. The keyframe lanes live on in the
effects panel (see [effects.md](effects.md#keyframes-in-the-panel)) and
on the timeline's volume rows, whose diamonds still work as the list
below says.

Each visual layer has a disclosure arrow left of its number. The arrow shows
all four properties under the layer, or hides them. The keys work like After
Effects:

| Key | Does |
| --- | --- |
| P, S, R, T | Show only position, scale, rotation or opacity (T is opacity, as in After Effects). Pressing it again hides it. |
| Shift + P/S/R/T | Add or remove that property, keeping the others shown. |

The keys act on the selected clip's layer, or on every visual layer when no
clip is selected. They are ignored while a text field is being edited, so
typing a layer name or a value is never interrupted.

Each shown property gets a row: the stopwatch, its name, its values at the
playhead, and the keyframe buttons. The label column widens from 150 to 300
points while any property row is showing. To the right, under the layer's
clips, the row's lane shows its keyframes as diamonds (yellow when the
playhead is on one). An eased side is pinched in, so a keyframe eased on
both sides reads as an hourglass, as in After Effects:

- Click a diamond to move the playhead to it.
- Drag a diamond to retime it; it snaps to frames and replaces any keyframe
  where it lands. **Option-drag** copies it there instead, with its value
  and eases, leaving a faint diamond where it is while dragged
  (`moveKeyframe(at:to:copying:)`). A copy is set by hand, so a Keyframing
  effect making its keyframes again leaves it alone. The graph editor keeps
  Option for pulling out a handle (above).
- Right-click for the ease presets and **Delete Keyframe**.

Which properties are shown is view state, not saved in the project.

## In the inspector

**History.** This section was removed with the layer transform.

With a clip selected, the inspector's **Layer Transform** section has the
same four rows for that clip's layer, plus **Reset Transform**.

## Numeric fields take arithmetic

Values are shown as text and turn into a field when clicked. Return or
clicking away enters what was typed; Escape cancels. What's typed may be
arithmetic, evaluated by `NumericExpression`:

- `+ - * /` with the usual precedence, parentheses, unary minus and
  decimals: `100+25` enters 125, `1920/2-40` enters 920.
- `x` or `×` also multiply, `÷` divides, spaces and commas are ignored.
  The decimal point is always `.`.
- Text that isn't a complete expression, or a result that isn't a finite
  number (such as `1/0`), leaves the value unchanged, with a note saying
  so (`RefusalNotice`).

This applies to all fillable numeric fields: the effect values and the
timeline settings' width, height and frame rate. In the settings sheet the
field shows the result when Return is pressed or focus leaves, and the form
reads it the same way, so pressing Create without leaving a field still
works. New numeric fields should use `NumericField`, or
`.evaluatesArithmetic(_:)` with `NumericExpression.evaluate` for a field
bound to text.

## Rendering

**History.** `PlacementAnimation` and `TransformStage` are gone, and the
built-in compositor is no longer used: `buildComposedTimeline` now plans
a tree of clips that `LayeredCompositor` draws, in preview and export
alike (see [effects.md](effects.md#one-compositor)).

The preview and export share `CompositionExporter.buildComposedTimeline`,
so animation looks the same in both.

- While flattening nested timelines, each placement collects a
  `PlacementAnimation`: its own orient-and-fit transform, then one
  `TransformStage` per enclosing layer, innermost first. A stage holds that
  layer's transform, the center of its timeline's frame, the time shift
  from that timeline to the root, and the fit from that timeline's frame
  into the next one out. A nested timeline's layers are transformed inside
  it, then the whole result by the layer that holds the nested timeline.
- The built-in AVFoundation compositor is kept (it handles HDR and runs on
  the GPU). Each layer instruction gets the transform and opacity at the
  start of its time range, then again on every frame inside a keyframe span,
  wherever the value changed. Outside all keyframe spans a layer gets one
  value per range, so unanimated layers cost nothing extra.
- Matrix ramps (`setTransformRamp`) aren't used: they blend matrix entries,
  which shrinks a layer midway through a turn. Per-frame values are exact
  at every rendered frame.
- Opacity of nested layers is group opacity: a nested timeline's layers are
  stacked first and the layer holding it fades the result as one picture,
  so its overlapping layers don't show through each other. The built-in
  compositor can only fade layer by layer, so a timeline where a fading
  nested timeline shows two of its layers at once is drawn by
  `LayeredCompositor`, in preview and export alike.

## Saving

**History.** The format version is now 2, and loading refuses a layer
with a `transform` key as an unknown key (see
[effects.md](effects.md#saving)). An animated value's `value` or
`keyframes`, and its keyframes' eases, are still written as described
below.

Each layer in `project.json` may have a `transform` object. It is absent for
untransformed layers, and each property in it is absent while it has its
default, so old files load unchanged and untouched layers add nothing to
diffs.

```json
"transform": {
  "position": { "keyframes": [
    { "time": "0/1s", "value": [0, 0] },
    { "time": "1001/24000s", "value": [-200, 35.5] }
  ] },
  "rotation": { "value": -30 },
  "scale": { "value": [50, 75] },
  "scaleLinked": false
}
```

- A property has either `value` or `keyframes`.
- A keyframe's `easeIn` and `easeOut` (`{"influence": 0.333, "speed": 0}`)
  are written only on eased sides.
- `position` is stored as the offset of the layer's center from the frame's
  center, so an untouched layer stays centered if the timeline's frame size
  changes. The editor shows it as an absolute position.
- Times are exact rationals like everywhere else in the file.

The format version stays 1; the field is optional. An older build would
ignore it, and drop the transforms if it saved the project.

## Not implemented yet

- Spatial (curved) motion paths for position, and
  separate easing per component.
- In the graph editor: a speed graph, and keeping linked Scale's aspect
  when dragging one component.
- **3D** (see [3d-scenes.md](3d-scenes.md)).
- **U** to show only animated properties, as in After Effects. The
  timeline's property rows it was meant for are gone, so where it would
  act is open.
