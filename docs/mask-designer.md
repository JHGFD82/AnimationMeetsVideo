# Mask Designer

Status: **planned, not implemented**. A designer for alpha, beside the
Motion and Keyframe Designers: it brings the keys, mattes and masks into
one place, draws selections on the picture (marquee, lasso, pen, brush),
combines them by adding, subtracting and intersecting, frame by frame,
and keeps the whole as one effect in the clip's stack. The effects it
combines stay in the library and work on their own as they do now.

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
whole, a line that says what it holds ("4 parts"), and **Open Mask
Designer**. It moves, turns off, copies, pastes and saves as a preset as
one effect, on a clip or an adjustment clip, anywhere in a stack: its
parts look at the picture that reaches it there.

**Mask Designer…** in a clip's menu opens the clip's Combined Mask, or
adds one at the end of its stack and opens that.

### Parts

A part is one of the effects there are now, or a drawn selection, which
is one of them too:

| Part | Made with | What it is |
| --- | --- | --- |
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
Each also has Invert, Expand, Feather and Amount, a switch, and a name;
those its effect already has are the effect's own, not shown twice.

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
Designer's. The picture being cut is the viewer's, above it, at any zoom.

- **Left: the parts**, top first, each with a small picture of its matte,
  its mode, its switch and its name. Drag to reorder or to move into a
  region. **Solo** shows one alone.
- **Right: the picked part's settings**, the effects panel's own rows,
  keyframe buttons included.
- **Along the top: the frames.** A strip of the clip's frames, with the
  picked part's keyframes under it, and buttons to step a frame or a
  **drawing**: the next frame that differs from this one, since footage
  animated on twos or threes holds each for several.
- **View**: Result, Matte, or Matte Over Picture. It is what the viewer
  shows while the designer is open and nothing else. Subject Mask's own
  View renders and exports as shown and has to be set back; this one
  can't be left on by mistake.
- **Undo, Redo, Cancel (⌘.) and Done (⌘Return)** work as in the other
  designers: a run is one step in the editor's history, and Cancel puts
  the clip back.

### Drawing on the picture

The viewer's tool picker gains **Marquee** and **Lasso** beside the
arrow, pen and brush, offered while the designer is open.

- A new shape takes the mode set beside the tools. Holding **Shift** when
  the drag starts adds, **Option** subtracts and both intersect, as in
  Photoshop. Shift pressed after the drag has started keeps a marquee
  square.
- The pen and Subject Mask's clicks keep their own uses of Option and
  Shift, so for them the mode comes from the control alone.
- A lasso's trail is fitted to few points with tangents, so it can be
  adjusted by hand. Escape drops a drag in progress.

### Frame by frame

- **Redraw.** With a part picked and its shape keyframed, drawing again
  on another frame replaces its shape from there on: a hold keyframe,
  not a blend, since a new drawing is a new outline. The redrawn outline
  needn't have as many points; a path keyframe already holds until the
  next where the counts differ.
- **Adjust.** Moving points or handles on a keyframed part sets a
  keyframe there, as now. **Blend to Next** on a keyframe eases between
  two shapes instead, for a mask following a pan.
- **Only Here.** A part can count on this drawing alone: its Amount gets
  hold keyframes, 0% on either side.
- **Subject** parts need none of this; their mattes already follow the
  footage by frame, and a fix holds for its whole drawing.

Shapes are keyframed in the clip's source time, so they follow it when
it is moved, trimmed or retimed. They don't follow the footage to
another clip: the same drawing placed twice is masked twice, unless the
effect is copied. [Step 7](#building-it) is about that.

### From a stack and back

**Combine into Mask** in the effects panel gathers picked keys and masks
that are next to each other into one Combined Mask, each set to
Intersect, which is what a stack does. **Separate** turns it back, and
is offered only while every part is a plain Intersect, as nothing else
can be said by a stack. A feathered edge crossing another can come out
slightly different ([below](#combining)). Chroma Key's Spill Suppression
becomes a Despill after the mask.

## How it works

### The model

A part holds an ordinary `Effect`:

```swift
struct MaskPart: Identifiable, Equatable, Sendable {
    var id = UUID()
    var mode: MaskCombining         // add, subtract, intersect, difference
    var inverted = false
    var effect: Effect              // .pathMask, .subjectMask, a key, …
    var inside: [MaskPart]? = nil   // a region's parts; nil for the rest
}

extension Effect { var maskParts: [MaskPart] }   // Combined Mask only
```

That is what lets the rest be reused: a part's controls, keyframes,
handles, input, Subject Mask fixes and saving are its effect's. The cost
is that a clip's effects are no longer all in `clip.effects`, which much
of the code walks or looks an ID up in. Two things settle it, before
anything else is built:

- **Looking one up** goes through one place. `clip.effect(id:)` and
  `editEffect` find parts too, and the handle sets, the pen, the brush
  and the keyframe graphs, many of which index `clip.effects`
  themselves, go through them.
- **Walking them all** goes through `clip.everyEffect`, for what must not
  miss one: `SubjectMaskMaker.stretches`, `EditingProject.subjectFixes`
  and `SubjectMaskFollowing` (a Subject part's mattes are never made
  otherwise), inputs (`CompositionFlattening`, `EditingProject`'s check
  for a timeline inside itself, `TimelineTree`, `ItemUses`,
  `PasteSources`, `ExportPreflight`), missing effects and packages,
  keyframing targets, and pasting, which gives parts new IDs.

Code that is about the stack's order (moves, Against, dragging) stays on
`clip.effects`. A part can't be read Against.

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

- **Path Mask and Subject Mask** already make a matte before they cut
  (`cut(_:by:frameToOutput:frame:)`, `subjectMatte`); that is split off
  and shared.
- **Matte**: its picture's alpha or brightness, as its mode says.
- **Packages** (keys, Box, Ellipse, Corner, Gradient): a kernel gives
  back the picture with its alpha changed, not a matte. It is handed the
  picture made opaque, and the alpha that comes back is the coverage.
  Every key therefore sees the picture that reaches the Combined Mask,
  not what the part above it left, which is what makes the order of Adds
  not matter. A person's own keying package works as a part unchanged.

Only alpha is taken from a part, so what a key does to color is lost:
a Color part doesn't offer Spill Suppression or View, and Despill goes
after the mask in the stack. Restore Lines works Against a Combined Mask
as against any cut (`EffectKind.cutsPicture`).

### Showing it

The designer's View and Solo go through `DrawingOptions`, which the
viewer's drawing has and renders and exports don't, so they can't be
baked in. While one is on, the viewer neither keeps the clip's finished
picture (`ClipPictureCache`) nor plays its background renders.

### Saving

A Combined Mask has `maskParts`, each with `id`, `mode`, `inverted` when
set, `effect` (written as any effect is) and `inside` for a region. The
key is taken on that kind alone, and only kinds that can be parts are
taken in it, so the strict reader still refuses what doesn't belong. It
is a new kind in the format there is: older projects open unchanged, and
an app from before it refuses a project that uses it, as with every
built-in effect added since. A part whose package is missing is held
within the mask and written back.

### Undo

`KeyframeDesignSession` already does what this needs, for the parts of a
clip it changes. It is made general and shared, rather than copied a
third time.

## Accessibility

By [accessibility.md](accessibility.md): each part is an element that
says its name, mode and whether it is on, with actions to change mode,
move up or down, move into a region and solo. A marquee can be added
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
- **Conversion**: a stack of hard masks combined, and separated, draws
  the same.
- **Real events**: marquee, lasso, modifiers, Escape, redrawing on a
  second frame. **Snapshots** of the card.

## Building it

Each step leaves the app working.

1. **Parts in the model**: `MaskPart`, `everyEffect`, lookups, saving,
   pasting. No UI.
2. **Drawing it**: coverage, the modes, regions, the render key.
3. **The effect in the panel**: Combine into Mask, Separate, and the list
   of parts with modes and switches. Combining masks is usable here,
   without the designer.
4. **The designer**: the card, its session, settings, handles on the
   picked part, View and Solo.
5. **Marquee and lasso**, their modifiers and the mode control.
6. **Frame by frame**: the strip, stepping by drawing, redraw as a hold,
   Only Here, Blend to Next. Stepping needs the drawings
   `SubjectMaskMaker.Drawings` works out while making mattes, found for
   footage without a Subject Mask too.
7. **Shapes that belong to the footage**: drawn once for a drawing, and
   there wherever that frame plays, as Subject Mask's fixes are. The shot
   in [subject-mask.md](subject-mask.md#why), placed seven times, is why.
   A new kind of part, so nothing before it changes.
8. **A wand**: a click selects the flat area under it out to its lines
   (`SubjectFixing.area`), made by frame in the background as mattes are.

Steps 1 to 6 are the request.

## Decisions made here

- **Mask Designer**, not Alpha Designer: the library, the pen and Subject
  Mask all say mask.
- **An effect holding effects**, not modes on the masks in the stack.
  Modes there would have to say which effects they span and what happens
  when another is dragged between them, and wouldn't be one effect to
  save.
- **Redrawing holds** rather than blending, as animation does.
- **Regions one level deep.**
- **Spill suppression stays out**: a mask changes alpha only.

## Not in this plan

- Tracking a shape to the footage's motion, and feather by point.
- Light wrap and edge color correction.
- Using one clip's Combined Mask on another layer without copying it.
