# Mask Designer

Status: **built**, but for the two later steps, shapes that belong to the
footage and a wand, and what [The designer](#the-designer) lists as left
out ([Building it](#building-it)). A designer for alpha, beside the
Motion and Keyframe Designers: it brings the keys, mattes and masks into
one place, draws selections on the picture (tracing an ink outline,
marquee, lasso, pen, brush), combines them by adding, subtracting and
intersecting, frame by frame, and keeps the whole as one effect in the
clip's stack. The effects it combines stay in the library and work on
their own as they do now.

## Why

Each key or mask cuts the picture the one above it left, so masks
stacked today can only intersect. Two Path Masks set to Keep Inside
leave only where they overlap
([pen-tool.md](pen-tool.md#not-in-this-plan)). "The character Subject
Mask finds, and this prop, but not the window behind her arm" can't be
said with a stack; nor can "key the green, but only in this corner". The
one exception, Subject Mask's Path, adds to the subject because it was
built into that effect.

## What the person sees

### One effect

A new effect, **Combined Mask**, in Keying & Masks. It holds a list of
**parts** and cuts the picture once, by what they make together. In the
effects panel it is one row: Expand, Feather, Keep and Amount for the
whole, a line that says what it holds ("4 parts"), and **Mask
Designer…**. It moves, turns off, copies, pastes and saves as a preset as
one effect, on a clip or an adjustment clip, anywhere in a stack: its
parts look at the picture that reaches it there.

Its parts are listed under it in the effects panel, each with a switch, its mode, its settings behind an arrow, and a
menu to move it, put it in a region or add to it; **Add Part** adds one.

In the designer, the ways to add one are buttons over the list
([Starting a mask](#starting-a-mask)).

**Mask Designer…** in a clip's menu, or the Design menu, opens the clip's
Combined Mask, or adds one at the end of its stack and opens that. One
added this way and left as it was goes again when the designer closes.

### Parts

A part is one of the effects there are now, or a drawn selection, which
is one of them too:

| Part | Made with | What it is |
| --- | --- | --- |
| Trace | clicking round a drawn outline ([below](#tracing-an-outline)) | Path Mask |
| Marquee | dragging a rectangle or an ellipse | Box Mask, Ellipse Mask |
| Lasso, Pen | dragging freehand, or placing points | Path Mask |
| Corners, Gradient | the + menu | Corner Mask, Gradient Mask |
| Color, Brightness, Difference | the + menu | Chroma Key, Luma Key, Difference Key |
| Subject | the + menu, then clicks and the brush | Subject Mask |
| Picture | dropping one from the browser | Matte |
| Region | see [Regions](#regions) | an outline with parts inside it |

Nothing drawn is final. A marquee keeps its handles for size, corners
and angle, and a lasso is a path whose points and tangents move, months
later as well as at once.

Each part has a **mode**: **Add**, **Subtract**, **Intersect** or
**Difference** (kept where one of the two is, not both). They combine
from the top of the list down, in the order listed, as a stack is drawn.
Each also has its effect's own settings (Keep or Invert, Expand, Feather,
Amount), a switch, and a name.

### Regions

A **region** is an outline with parts of its own, which count only
inside it. Draw a lasso round a hand, choose **Select Within**, and
whatever is added next goes inside: a Color part there keys the hand's
corner and nothing else, and a Subtract takes a bit back out. The region
then joins the rest by its own mode, as any part does. With nothing in
it, it is its outline.

Regions don't go inside regions. Two levels say everything in the
request, keep the list readable, and leave a file's shape finite.

### The designer

A card along the bottom of the editor (`DraftCard`), as the Keyframe
Designer's (`MaskDesigner`). The picture being cut is the viewer's, above
it, which stays lit and works as always, with its tools, handles and
zoom; the rest of the editor is dimmed and keeps still. What is drawn
becomes a part of the mask, since the mask, or a part of it, is picked.

- **The parts and their settings** are the effects panel's own rows for
  this one mask, keyframes along time included, in the place the side
  panel leaves free while the designer is open. Picking a part puts its
  handles on the picture. A part's row is drawn again only when the part
  changes (`MaskPartRowKey`), and its menu is made as it opens: with
  either done at every edit, each mask drawn slowed the next.
- **Along the top**: Play, the time and a loop of the clip, as every
  designer of an effect has, to see whether the mask keeps to what it
  follows; and buttons to step a frame or a **drawing**, back or
  on: the next frame that differs from this one, since footage animated
  on twos or threes holds each for several. Then, with a part picked,
  Solo and what can be done to one of its kind on this drawing: Redraw for
  a drawn shape, Blend to Next for one with another shape after this one,
  and Only Here ([below](#frame-by-frame)), in a menu, This Drawing, where
  the window is too narrow for them. What doesn't apply isn't shown.
- **The clip's stretch of the timeline**, under it, with the playhead,
  the loop bar, the markers and the beats
  ([timeline.md](timeline.md#in-the-designers)).
- **The strip of drawings** ([below](#the-strip-of-drawings)), under that.
- **View**: Result, Matte, or Matte Over Picture. It is what the viewer
  shows while the designer is open and nothing else. Subject Mask's own
  View renders and exports as shown and has to be set back; this one
  can't be left on by mistake. **Solo** shows the picked part alone, with
  what is in it.
- **Undo, Redo, Cancel (⌘.) and Done (⌘Return)**, in the card's title
  strip, work as in the other designers: a run is one step in the editor's history, and Cancel puts
  the clip back.

Left out for now: small pictures of each part's matte, and dragging a part to another place in the list or into a
region, which its menu does.

### Starting a mask

A mask with nothing in it has no settings to show, so the designer shows
the ways to make its first part instead (`MaskStart`), each with what it is
for: **draw on the picture** with Trace, Pen, Rectangle, Ellipse or Lasso,
or **find in the picture** by Subject, Color, Brightness or another
Picture, with the other keys and masks under More. One that draws picks the
viewer's tool and says what to do with it; one that finds is added at once,
its settings open. Once there is a part, the same ways are a row of buttons
over the list (`MaskAddBar`), and the mask's settings and parts are under it.

- **The viewer offers only what works on the mask** while the designer is
  open (`ViewerCanvasState.offers`): Arrow, Pen, Trace, Marquee and Lasso,
  and the Brush with a Subject part picked. Shape makes a clip of its own,
  and the Tape Scrubber cuts nothing. The pen draws masks, without its Shape
  | Mask choice.
- **Each shape drawn is a new part.** The way it joins starts at Add there,
  not Replace, and is set beside the buttons while a tool that draws is
  picked. After **Redraw** on a path, the next outline traced or lassoed on
  that frame is that part's shape there instead; the row says so, and **Add
  Instead** makes it a part of its own.
- Closing the designer puts the arrow back, and the pen and the way shapes
  join as they were.

### Drawing on the picture

Built. The viewer's tool picker has **Trace** (⇧P), **Marquee** (⇧M), a
rectangle or an ellipse, and **Lasso** (⇧O), beside the pen. They need no
designer, which uses the same ones: they mask the selected clip.

What a shape drawn does to the mask picked in the effects panel is set
beside the tools, or for one drag (or Trace's first click) by the keys
held as it begins, as in Photoshop:

| Held | The new shape |
| --- | --- |
| nothing | **Replaces** the drawn mask picked, keeping its settings, its mode and its place; it is what the control beside the tools starts at |
| **Shift** | adds |
| **Option** | takes away |
| both | leaves only where the two overlap |

- Picked is a Combined Mask or a part of one: the new shape is a part of
  it, in the same region. Picked is any other mask or key: the two become
  a Combined Mask. So drawing a second shape with Shift held is all it
  takes to combine masks.
- Nothing is picked: a new mask at the end of the stack.
- A part from Add Part with no shape yet is filled by the next shape
  drawn. A marquee with keyframes is never replaced, only joined.
- Shift pressed after a marquee's drag has begun keeps it square. Return
  adds one in the middle of the frame, for the arrows to move and size.
- A marquee is a Box or Ellipse Mask, upright on the screen as it was
  dragged, whatever the clip is turned by, with hard edges.
- A lasso's line is fitted to few points with tangents, within a pixel
  and a half, to be adjusted by hand. **Smoothing**, in the Tool Options,
  is that distance: up to 12 pixels, for a hand that shakes. Escape drops
  a drag in progress.
- The pen and Subject Mask's clicks keep their own uses of Option and
  Shift, so for the pen the way comes from the control alone: a new mask
  begun with a Combined Mask picked is a part of it.
- With the Mask Designer open, a Trace, marquee or lasso on its clip is
  always a part of its mask, as is a path of the pen's: with nothing
  picked yet, as for a moment after it opens, or something else picked, it
  counts as the mask picked. It starts at Add there
  ([above](#starting-a-mask)).

`MaskDrawing` holds the rules, shared by the three (`TraceTool.aim`).

### Tracing an outline

Built, as the viewer's **Trace** tool (⇧P). What it does to the mask
picked is [as for any shape drawn](#drawing-on-the-picture).

The fast way to select a drawn thing. Click on its black outline, move
roughly along it and the selection runs along the line itself; click
again on the first point and everything within the lines is selected,
whatever is drawn inside.

- **Clicks fix points.** A click starts the outline, and each one after
  fixes a point where it is clicked, at a corner or a sharp turn (a lock
  of hair's tip), moved only onto a line within **Click Snap** of there (4
  points of the screen, up to 20, or Off; a dot at the pointer shows where
  it lands): the way goes through it, so a hairpin's two sides
  are both kept. Between clicks nothing is fixed: the line from the last
  point follows the pointer, drawn bright, and moving back over a stretch
  redraws it. A click on the first point (a ring shows when it is near)
  closes the outline; a **double-click** closes it straight back from
  there. **Delete** takes back the last point and **Escape** all of them.
- **Each click is undone on its own.** While an outline is traced, Undo
  (⌘Z, or the Edit menu's) takes back the last click, or the Return that
  found the rest, and Redo puts it back. The clicks aren't steps of the
  project's history: `TraceUndoResponder` takes Undo before the project,
  or the Mask Designer's card, does, while the viewer is the active panel.
  The mask made is one step there. Undoing it, if nothing was changed
  since and the playhead is still on that frame, also brings the outline
  back as it was before the click that closed it, to go on from. Escape,
  another clip or another tool lets the clicks go for good.
- **It needn't be exact.** The line within a reach of the pointer (a
  circle shows it) is what is followed. The brush narrows by itself
  where another line comes near or the line turns ahead, so the pointer
  has to be nearer there; **[** and **]** set the most it reaches.
- **The pointer can leave the viewer.** Past its edge the line goes on
  along the frame's edge, as near the pointer as it can be.
- **It can finish the loop.** **Return** while clicking looks for the
  rest of the outline from the last point back to the first, and shows
  it dashed. **Return** or a click on it takes it; clicks that begin and
  end on it replace that stretch. **Escape** lets it go. Where lines
  meet (an arm crossing a body) only the person knows which is meant, so
  it prefers to go straight on and leaves the rest to clicks.
- **Inner lines don't matter.** Folds, hair and a face are inside the
  loop and come along. That is what tells it from a wand, which stops at
  the first line it meets. A gap to see through, as between arm and
  waist, is traced too, as a Subtract.
- **The Tool Options** (the button beside the tools) hold how it traces,
  remembered per Mac: **Sensitivity**, **Reach** (as [ and ]), **Click
  Snap**, **Widest Line** and **Edge**, with **Reset**, and what [Snap Mask
  to Lines](#snapping-a-mask-to-lines) needs.
- **Sensitivity** is how faint a line may be. Turned up it finds a step
  between two dark colors, as dark hair on a dark ground; turned down it
  keeps to strong ink where the picture is busy. **Show Lines Found**
  colors what counts over the picture, as dragging Sensitivity does
  meanwhile, so it needn't be guessed. On one dark still, all the way up
  put 92% of a careful trace on lines, from 73%, and made a loose one
  (20 pixels off) worse: with more to follow, a smaller Reach helps.
- **Edge** says which side of the line is cut: **With Line** (the
  default: the outline goes with the object, as Subject Mask's does),
  **Middle** or **Without Line**. **Widest Line**, beside it, is how
  thick a line may be: 8 pixels of a frame 1080 high unless changed.
- **Breaks are bridged** straight across, and where there is no ink, as
  against a black background, it follows the change in brightness. Where
  there is neither, it goes where the pointer went.
- **What it leaves is a path**: a Path Mask with points and tangents, to
  be adjusted with the arrow and pen as any other.
- **Next Drawing** takes the outline on. It goes to the next drawing,
  finds the lines near where the last ones were, and shows the new
  outline dashed: Return takes it as a hold keyframe, **⇧Return** also
  goes on to the drawing after, and clicks correct a stretch of it,
  begun with a click on it and ended with a double-click on it.
  Where less than 93% of it lies on lines, since the object jumped or
  turned, it says how much does.
- **It keeps hairpins.** Where the outline Next Drawing starts from turns
  sharply (more than 100°, as round a lock's tip), the line nearest
  there is a fixed point, as if clicked; elsewhere its reach narrows
  near other lines and turns as the brush does.

### Snapping a mask to lines

**Snap Mask to Lines** cleans up a Path Mask drawn roughly with the pen: its
outline moves onto the drawn lines near it. It is in the mask's menu in the
effects panel and the Mask Designer, in its Path's menu, and in the Tool
Options of the pen (drawing masks), Trace, Marquee and Lasso. **Snap All
Keyframes to Lines** does that to each shape the mask has, on the drawing
there. Either is one undo step, and a note says how much of the outline is on
lines (`LineSnapModel`).

- **Which mask**, from the Tool Options: the Path Mask picked in the
  effects panel. With something else picked there, as the Combined Mask, or
  nothing, it is the one the pen drew last, or else the only one with a
  closed path at the playhead, and it is picked then; with several it asks
  for one to be picked (`LineSnapTool.aim`). While lines are looked for the
  buttons say so and take no press.
- **What has no line near it stays as drawn**, points and curves: an edge that
  cuts across a flat color, or lies past the frame. Trace goes round one line;
  this may go from one to another and leave them between.
- **Whose lines** is **Lines From**, in the Tool Options. **This Clip** reads
  the picture that reaches the mask. **Layers Below** reads what is under the
  clip: a thumb over a photo that was replaced is drawn there, and the photo
  has no line to find. **Automatic** tries both and takes the one the outline
  fits better, the clip's own unless those below fit clearly better
  (`LineSnapTool.better`). All of a mask's keyframes go by the same one. Where
  the layer below shows the same drawing, as under a clip already cut out,
  both can fit, so the note says which was used.
- **The line stays with the picture it is drawn in**: kept with the clip's
  own, and left showing where the clip is cut away over a layer below.
  **Edge**, in Trace's options, says otherwise, as it does for a trace.
- **How far** it looks is two thirds of **Reach**, 16 pixels unless
  changed. That is one setting with Trace's, and in the Tool Options of
  every tool that draws masks. It is less than Trace looks, since a mask drawn is nearer its lines than a pointer following
  them. In a thin part of a mask it is less than half way to its other side.
  Where the outline would cross itself, as between two fingers, lines are
  looked for nearer just there, and in the end it stays as drawn there; the
  rest is snapped all the same. Sensitivity and Widest Line count too.

`LineSnapping` looks across the outline at every pixel along it for the line's
edge, and picks the way round that is on lines, near what was drawn and
smooth, at once for the whole loop: a line that crosses doesn't take it away,
and it may turn onto another only at little cost where a corner was drawn. The
result is fitted with few points where it moved. On ten masks of real footage,
their points moved up to 8 pixels at random, about 90% of the outline came back
to within 1.5 pixels, from 20%.

**Thin tips**, as of hair, are then put where their lines end
(`LineSnapping.tipped`). Looking across the outline can't do that: toward a
tip its two lines run together, and how far the tip is off is along them. So
at each place the outline turns back by more than some 120 degrees, the end is
looked for, within the reach, that both sides go to with ink all the way and
none beyond. A dark band beside the tip goes on past any end, so the tip isn't
drawn onto it. Where nothing fits, as at a round fingertip, or where it would
make the outline cross itself, the tip is left as the lines across it put it.
On tufts drawn by hand 1,440 ways in a synthetic picture, those off by more
than 3 pixels near the tip went from 20% to 2.5%. A tip that is itself behind a
dark band, or drawn farther off than the reach, still has no end to find.

### Frame by frame

- **Redraw** gives the picked part a shape of its own from this drawing
  on: a keyframe at the drawing's first frame, where the playhead goes,
  with the shape it had, to be adjusted or drawn again. It holds, and so
  does the one before it, rather than blend, since a new drawing is a new
  outline. A path that is keyframed is redrawn by just drawing on another
  frame, and needn't have as many points: they are matched by shape
  ([mask-path-keyframes.md](mask-path-keyframes.md)), for Blend to Next.
- **Adjust.** Moving points or handles on a keyframed part sets a
  keyframe there, as now. **Blend to Next** eases a shape into the one
  after it instead, for a mask following a pan.
- **Only Here.** A part can count on this drawing alone: its Amount gets
  hold keyframes, 0% on either side. Used again on another drawing, it
  counts there instead.
- **Subject** parts need none of this; their mattes already follow the
  footage by frame, and a fix holds for its whole drawing.

#### The strip of drawings

One small picture for each drawing of the shot, not each frame, with what
the mask cuts tinted as in Over Picture, whatever the viewer shows; with
Solo on, what the picked part cuts. A drawing the mask slips on shows
without playing the shot. A click goes to a drawing's first frame, the one
at the playhead has a yellow edge, and an amber diamond marks those where
the picked part has a shape of its own, so redrawing a shot is going along
the strip.

The drawings are found from the clip's start, in the background, by the
measure Next Drawing goes by, on what reaches the mask (`MaskDrawings`,
`DrawingRuns`). Every frame is looked at once, and not while the timeline
plays. A camera that moves gives every frame a picture. An edit of the mask
leaves them as found and has the pictures drawn again once it rests, those
in view first, at the size they show (`MaskPicture(showing:)`).

Shapes are keyframed in the clip's source time, so they follow it when
it is moved, trimmed or retimed. They don't follow the footage to
another clip: the same drawing placed twice is masked twice, unless the
effect is copied. [Step 8](#building-it) is about that.

### From a stack and back

**Combine into Mask** in the effects panel makes the picked keys, mattes and
masks one Combined Mask, each set to Intersect, which is what a stack does;
with one picked, it is the first part of a new one. **Combine All Masks** does
that to every one on the clip. The Mask Designer says when the clip has masks
outside the one it is open on, and **Bring Them In** makes them its parts.

- **A Combined Mask among them** takes the rest in, after its own parts. A
  second one gives it its parts, where those only cut (Intersect or Subtract
  after the first). One whose parts add, or with an Expand, Feather, Keep or
  Amount of its own, has to come first, so of two such one stays apart.
- **They needn't be next to each other.** The mask goes where the first or
  last of them was, whichever has less between. A correction or an effect
  that is off doesn't matter to a shape; a move or a blur does, and so does
  any color change to a key.
- **When the picture may have changed, a note says so**: what was between,
  what stayed apart, or an effect that reads the picture before one of them
  (Restore Lines) and now reads it before all. Otherwise it is as it was
  (`EditingProject.gatherMasks`).

Effects can't go between a Combined Mask's parts, so parts can be taken
out of it:

- **Split Off**, in a part's menu, makes that part a mask of its own in
  the stack, before the Combined Mask if it was its first part, else after
  it. Any effect can then go between the two.
- **Separate**, in the mask's menu, does that to every part.

Masks in a stack each cut what is left, which is what Intersect does. A
Subtract is split off keeping its other side (Keep, Invert or the matte's
inverted take), which cuts the same. An Add or a Difference can't be said
by a stack: split off, it cuts as an Intersect, so what only one of the
two kept goes. A part with others inside it, or from a mask whose own
Expand, Feather, Keep or Amount are set, becomes a Combined Mask of its
own with those settings.

A feathered edge crossing another can come out
slightly different ([below](#combining)). Chroma Key's Spill Suppression
becomes a Despill after the mask.

## How it works

### The model

A part is an ordinary `Effect` in the clip's own list, which says whose
part it is (`CombinedMask.swift`):

```swift
struct MaskPart: Equatable, Sendable {
    var mask: UUID                  // the Combined Mask's effect
    var mode = MaskCombining.add    // add, subtract, intersect, difference
    var within: UUID?               // the region, another part, it is in
}

extension Effect { var part: MaskPart? }
```

The first plan nested the parts inside the Combined Mask's effect. Much
of the code walks `clip.effects` or looks an ID up in it (handles, the
pen, the brush, keyframe graphs, Subject Mask's matte maker, inputs,
missing packages, pasting), and each place would have had to learn to
look inside. Kept beside it they are all found as they are, the way the
Keyframing effects that drive a control already are. What it costs is
that code about the stack's order must leave them out:

- **What the stack is** skips them: `TimelineClip.stackEffects`, Against
  (`effectsAbove`), the clip's count of effects, thumbnails, and
  `StackFolding`, which draws them only through their mask.
- **Order.** `settleMaskParts` puts parts just above their mask, a
  region's after it, and lets go of what no longer stands: a part whose
  mask is gone is an effect of its own. Every edit that moves effects ends
  with it. Drawing doesn't depend on it, only on the order among parts.
- **Together.** Deleting, duplicating, copying and saving as a preset
  take a mask's parts, and a region's, with it; pasting gives them new
  IDs and points them at each other.

Every mask has Keep and every key Invert, so a part has no switch of its
own for that.

### Combining

`StackFolding` makes one new step, `ResolvedStep.combinedMask`, of the
parts' settings at that moment. The compositor draws each part's
**coverage** (0 to 1 a pixel) and combines them:

| Mode | Kept so far `k`, the part `p` |
| --- | --- |
| Add | max(k, p) |
| Subtract | min(k, 1 − p) |
| Intersect | min(k, p) |
| Difference | abs(k − p) |

A part's Amount then mixes between `k` and the result, so at 0% it does
nothing. Greatest and least, not sums and products, so that a shape
added twice is the same shape with the same feather; Subject Mask adds
its Path this way already. Stacked masks multiply, hence the slight
difference in Combine into Mask where two soft edges cross.

The list starts from nothing when its first part is an Add or a
Difference, and from the whole picture when it is a Subtract or an
Intersect, so "everything but this" needs no part for everything. A
region's list is the same, then cut to its outline.

A part that has nothing to say (an open path, no picture dropped, a
matte not made yet) is left out as if it were off, as each does nothing
in a stack today. With none left the effect cuts nothing.

Then the whole is expanded, feathered, turned by Keep and mixed by
Amount, and cuts the picture once with the compositor's `cut`.

### Coverage of each part

Each part's own step is drawn on the picture made opaque, and the alpha
that comes back is its coverage (`MaskCoverage`), whether it is a path, a
matte or a package's kernel, so a part cuts exactly as its effect does
alone. A Subject Mask's matte not made yet, or a picture that can't be
read, leaves the part out. Every key therefore sees the picture that reaches the Combined Mask,
not what the part above it left, which is what makes the order of Adds
not matter. A person's own keying package works as a part unchanged.

Only alpha is taken from a part, so what a key does to color is lost:
a Color part's Spill Suppression and View do nothing, and Despill goes
after the mask in the stack. Restore Lines works Against a Combined Mask
as against any cut (`EffectKind.cutsPicture`).

### Following a line

Restore Lines finds outlines too, but in a kernel, to paint them: it
gives back a picture, not where a line goes. `InkSnap.lines`, which
Subject Mask snaps with, gives the same knowledge to code: how much
darker than both its sides each pixel is (`ink`), and how strong the edge
is there (`barrier`, ink and steps in brightness). Trace is built on
that, with one thing added: `InkSnap` looks 3 pixels each way (at 1080),
which finds lines up to about 6 pixels wide, so a wider one needs the
reach as a setting, as Restore Lines' Widest Line is.

1. **The picture** (`MaskPicture`) is the one that reaches the mask: the
   clip composed alone with the effects above it, at the timeline's full
   size, once the playhead rests on a frame, whatever the viewer's size
   or quality, so a trace doesn't depend on them.
2. **The line** (`InkTrace`, new, in `Analysis/`) is, between two
   clicks, the cheapest way that passes through the clicked points and
   within reach of each place the pointer passed in turn: along ink costs
   little, off it a lot. The way from the last point is kept as the
   pointer moves and only extended, so it keeps up, past the viewer too.
   The reach at each place is narrowed to a little short of the nearest
   ink not joined to the line there, or of a turn of more than 60°
   ahead, down to 6 pixels. Finishing the loop is the same search
   without the pointer.
   **Next Drawing** (`OutlineCarrying`) first finds where the object went,
   by matching patches of the old drawing just inside the outline, then
   follows the lines along the moved outline.
3. **The area** is what the loop encloses. With Line takes in the ink
   joined to the loop as far out as the line is thick, so a line of
   changing width is followed on its outer side; Without Line leaves its
   inner half out. How far that is, each side of the loop, is taken as
   it mostly is along some 50 pixels of it (a third of the way up), not
   pixel by pixel: dark background touching the line, as rocks or
   foliage, would otherwise add bumps, and a line meeting it nicks.
4. **The path** is fitted to that area's edge within 0.8 of a pixel, with
   corners kept as corners (tips of hair), in as few points as do it.

Since the result is an ordinary path, drawing and exporting know nothing
of lines: nothing is analyzed in the background, and footage changed
later doesn't move a trace.

`INK_TRACE_BENCH=<folder>` for `InkTraceBenchmark` scores it on real
frames beside masks of them. On eight 1080p frames of cel animation, with
drags up to 16 pixels off the line, a trace overlapped the frame's Subject
Mask by 0.98 or more, from 0.93 to 0.98 for the drag alone. Those masks
were snapped to lines themselves and not drawn by hand, so that says the
two agree, not that both are right. Finishing a loop from two thirds of
the way round is less sure: over 0.94 on most, but as low as 0.57 where a
line of the background runs on from the outline, which is why it is shown
before it is used. Carried to the next drawing of a figure walking,
outlines overlapped by 0.97 on average, and the share on lines fell below
0.93 where they went wrong.

### Showing it

The designer's View and Solo are settings of the project the viewer is
given and no other (`EditingProject.viewingMask`, applied where Show Up
to Here is): renders, exports and the saved file never see them, so they
can't be baked in.

### Saving

A part is written as any effect is, with `part`: `mask`, `mode` and, in a
region, `within`. Only kinds that can be parts take it, so the strict
reader still refuses what doesn't belong. It is a new kind in the format
there is: older projects open unchanged, and an app from before it
refuses a project that uses it, as with every built-in effect added
since. A part whose package is missing stays its mask's and is written
back.

### Undo

`KeyframeDesignSession` does it, and `KeyframeGraphHUDs` opens and closes
the card, for this designer as for the Keyframe Designer. A mask made to
work on isn't a step: undo stops at it.

### Opening it

As the other designers open ([motion-designer.md](motion-designer.md)):
whatever asks names the clip and timeline it shows at the click
(`KeyframeGraphHUDs.openMaskDesigner`), and the surface answers with the
project it has then. A closure set up as the window appears won't do: the
window starts with an empty project, and the item did nothing in any.

### The live viewer

A draft card keeps every click from the window under it. This one names
the part it leaves working (`DraftCard.liveFrame`, the viewer's): the dim
has a hole there, `WindowInputBlock` lets its events through, and the
surface disables its other panels one by one rather than all together. A
monitor counts as the viewer's only when all of it is inside, so one that
spans the editor is still kept quiet.

## Accessibility

By [accessibility.md](accessibility.md): each part is an element that
says its name, mode and whether it is on, with actions to change mode,
and move up or down or into a region. A marquee can be added
without a drag, in the middle of the frame, and moved and sized with the
arrows through its handles; a path has the pen's keys. Matte Over
Picture's tint is never the only sign of what is cut: Matte shows it
without color.

## Testing

- **Model**: parts found, edited, copied, pasted with new IDs, saved and
  read back; every place listed under [The model](#the-model) meets a
  Subject Mask, an input and a missing package inside a part.
- **Compositor**, on pictures whose answer is known, as `KeyingTests`:
  each mode, hard and feathered; both starting cases; a key inside a
  region clearing nothing outside it; a shape added twice unchanged; a
  part left out; one plain part the same as its effect alone.
- **Tracing**, on drawn test pictures: a line followed from a pointer
  several pixels off it, a click at a lock's tip keeping both sides, the
  brush narrowing beside another line and before a corner, the pointer
  past the viewer followed along the frame's edge (with real events), across a break, past a junction, on black; inner
  lines ignored; each Edge on a line of changing width; an outline moved
  between two drawings found again, and one gone refused.
- **Conversion**: a stack of hard masks combined, and separated, draws
  the same.
- **Real events**: marquee, lasso, modifiers, Escape, redrawing on a
  second frame. **Snapshots** of the card.
- **Speed**: `MaskDesignerGrowthProbe` draws 24 masks and times each
  one's clicks ([AGENTS.md](../AGENTS.md)). On an M2 Max, in a debug
  build, a click takes the main thread about 45 ms with one mask and 65
  with 24; before the rows were kept, over 90.

## Building it

Each step leaves the app working.

1. **Trace**, on a Path Mask as it is today: `InkTrace` and its
   benchmark, then the tool, finishing the loop, Edge and Next Drawing.
   **Built.**
2. **Parts in the model**: `MaskPart`, saving, pasting. **Built.**
3. **Drawing it**: coverage, the modes, regions, the render key.
   **Built.**
4. **The effect in the panel**: Combine into Mask, Separate, and the list
   of parts with modes and switches. Combining masks is usable here,
   without the designer. A trace with a Combined Mask picked is a new
   part of it. **Built.**
5. **The designer**: the card, its session, settings, handles on the
   picked part, View and Solo; Trace making parts, with modes. **Built.**
6. **Marquee and lasso**, their modifiers and the mode control. **Built.**
7. **Frame by frame**: stepping by drawing (`MaskPicture`, which tells
   drawings apart as `SubjectMaskMaker.Drawings` does), redraw as a hold,
   Only Here, Blend to Next. **Built**, with the strip of
   drawings.
8. **Shapes that belong to the footage**: drawn once for a drawing, and
   there wherever that frame plays, as Subject Mask's fixes are. The shot
   in [subject-mask.md](subject-mask.md#why), placed seven times, is why.
   A new kind of part, so nothing before it changes.
9. **A wand**: a click selects the flat area under it out to its lines
   (`SubjectFixing.area`), made by frame in the background as mattes are.

Steps 1 to 7 are the request.

## Decisions made here

- **Mask Designer**, not Alpha Designer: the library, the pen and Subject
  Mask all say mask.
- **An effect with parts**, not modes on the masks in the stack.
  Modes there would have to say which effects they span and what happens
  when another is dragged between them, and wouldn't be one effect to
  save. The parts are kept [beside it](#the-model), not inside it.
- **Redrawing holds** rather than blending, as animation does.
- **A trace becomes a path**, not a matte found again on every frame: it
  can be adjusted by hand, and what was approved is what exports.
- **Regions one level deep.**
- **Spill suppression stays out**: a mask changes alpha only.

## Not in this plan

- Tracking a shape to the footage's motion, and feather by point.
- Light wrap and edge color correction.
- Using one clip's Combined Mask on another layer without copying it.
