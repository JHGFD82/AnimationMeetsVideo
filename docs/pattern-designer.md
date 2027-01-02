# Pattern Designer

Status: **built**. Tessellations and repeating patterns
as items of the project: a **pattern** is a timeline of its own whose
art repeats without end, made in a designer beside the Motion, Keyframe
and Mask Designers, and placed on the timeline as footage is. It brings
five things that are useful without it: a Solid generator, layers that
mask layers, animated pictures as video, clips that run on past their
end, and snapping in the viewer. Instances can [alternate in
color](#alternating-colors).

Spelling is American throughout, as the app's is: color, neighbor.

## The app in brief

Animation Meets Video is a video and animation editor for the Mac,
written in Swift with SwiftUI, AVFoundation, Core Image and Metal. It
runs on macOS 27 and later (`Package.swift`). What this plan takes for
granted of it:

- **A project** holds media files and **timelines**. A timeline has a
  frame size, a rate, a color space and a stack of **layers**, the top
  one drawn last. A layer holds **clips**, one after another. A clip
  plays a media file or another timeline (a **nested** timeline), or is
  a shape or text, or is an **adjustment clip**, which has no picture
  and applies its effects to the layers below.
- **Every clip has an effect stack**, applied from the top down in the
  order shown: moving an effect changes the picture. Transform
  (position, scale, rotation, opacity), Blending, grading, blurs, masks
  and the shapes themselves are all effects in that stack. Transitions
  come after it. Most values can have keyframes. An effect either works
  on each pixel alone or reads the pixels around it, and much of the
  drawing below turns on which ([effects.md](effects.md)).
- **The window** has a browser (media, timelines and generators, which
  are the shapes and text), a viewer showing the picture, an inspector
  and an effects panel for the selected clip, and the timeline. The
  viewer can draw at Full, Half or Quarter size to keep up; exports are
  always full size.
- **Matte** is an effect that cuts one clip with a picture from the
  browser, by its alpha or its brightness (luma).
- **The canvas margin** is the room kept around the frame for pictures
  that reach outside it, half a frame on each side unless changed.

Code names that exist today, for finding the parts meant:

| Name | Is |
| --- | --- |
| `EditingProject`, `Timeline`, `TimelineLayer`, `TimelineClip` | The model, all value types. `ClipSource` says what a clip plays. |
| `ProjectState`, `ProjectHistory` | The open project, shared by its windows, and its undo history. |
| `DrawClip`, `GroupDraw` | What the compositor draws: a tree of clips, a group being a nested timeline. |
| `LayeredCompositor` | Draws that tree for one frame, in the viewer and in exports. |
| `ShapeRendering` | Fills shapes and text, with Core Graphics. |
| Render key | A text of all that decides a stretch's picture, so equal keys mean equal pictures; finished renders are kept by it. |
| `NestingLimit`, `FrameMemory`, `fitsTexture` | Limits on how deep and how many clips are drawn, on a frame's memory, and on the largest picture the GPU holds. |
| `PasteSources` | What a copied clip carries to another project: its media and its nested timelines, whole. |
| `RemovalRequest` | The question asked before deleting something in use. |
| `ViewerHandleSet` | The handles drawn over the viewer's picture. |

Names this plan adds, which aren't in the code yet: `PatternSetup`,
`patternPlacement`, `cellReach` and `WindowMode`. In this document the present tense
is used for both; [What is there already](#what-is-there-already) and
"today" mark what exists.

## How the existing designers work

The Motion, Keyframe and Mask Designers share one shape, which this one
takes where it can. They are built in two places: the Motion Designer
has a controller and session of its own (`MotionDesignController`,
`MotionDesignSession`), and the Keyframe and Mask Designers share
`KeyframeGraphHUDs` and `KeyframeDesignSession`.

- The Motion Designer opens on a run of clips on one layer, the other
  two on one clip, named at the click.
- Changes reach the project as they are made, so the viewer and the
  timeline show them at once. The editor's history holds them back
  meanwhile (`ProjectHistory`).
- A card (`DraftCard`) rises along the bottom of the window with the
  designer's own controls, and the rest is dimmed and takes no input.
  The Mask Designer alone keeps a part of the window working, the
  viewer, by giving the card its rectangle (`DraftCard.liveFrame`).
- Opening the Keyframe or Mask Designer replaces whichever of those two
  is open.
- Undo and Redo work within the session. **Done** records its changes
  as one step in the editor's history; **Cancel** puts the clips back as
  they were when the designer opened, and leaves no step. ⌘Return is
  Done and ⌘. is Cancel; Escape only lets go of a drag or a selection.
- The Motion Designer locks its clips (`ProjectState.lock`), so an edit
  from another window is refused. The other two don't lock: an edit made
  elsewhere meanwhile is recorded as a step of its own when they close.

This designer keeps most of the window working, so it is a mode of the
window with a card in it rather than a card over a dimmed window;
[The designer](#the-designer) says what that means and [Issues
expected](#issues-expected) what has to grow.

## Glossary

Each has this one meaning here, in the interface and in the code, and
is one string key when a string catalog exists (a term may still take a
second form where a language needs one in a sentence).

| Word | Means |
| --- | --- |
| **Pattern** | The item in the project: a timeline with a cell and a layout. |
| **Pattern clip** | One placement of a pattern on a timeline. |
| **Art** | What is on the pattern's layers, drawn once by the person. |
| **Cell** | The plain shape, such as a rectangle or hexagon, that the person sizes. One instance's room, not the lattice's unit cell of crystallography, which is the Period here. |
| **Stagger**, **Lean** | The two ways a parallelogram cell departs from a rectangle: rows slid along by a fraction of the width, or columns down by a fraction of the height, which is Stagger with its **axis**; or the cell skewed so its sides lean. Either alone gives every parallelogram lattice; both are offered because they make different cells to draw in. |
| **Spacing** | Room kept between the art and the cell's edge by Fit Cell to Art and Follow Art. Never a gap between cells. |
| **Instance** | One appearance of the art and its cell in the plane. The layout makes them all from one. |
| **Home instance** | The instance the person edits; the others follow it. |
| **Layout** | The rule that places the instances, chosen by name: Grid, Hexagon, Pinwheel. |
| **Symmetry** | Which slides, turns and flips a layout uses. There are 17, the wallpaper groups; layouts with different cells, as Grid and Hexagon, may share one. |
| **Cut to Cell**, **Overhangs** | What a layer does at the edge of its cell: stop there, as a background does, or reach whole into the neighboring instances. |
| **Tile** | The shape one instance really fills: its cell, as [reshaped](#sizing-the-cell-to-the-art) by art that overhangs it. With no overhang it is the cell. |
| **Stride** | One of the two shortest slides that leave the whole pattern looking as it did: on Grid, the cell's two edges; on others [longer](#layouts). Sliding the art by a whole stride leaves it where it was. Where there are colorings, a stride of the colored pattern may be several of these. |
| **Lattice** | All the places the two strides lead to from one point: the grid under the pattern, whatever its cells look like. A place given in strides rather than pixels is in lattice coordinates. |
| **Mirror line**, **turning point** | A line the layout flips the art over; a point it turns the art about. |
| **Glide** | A flip over a line together with a slide along it. The line is the glide's **axis**. |
| **Fit** | The scale at which a pattern's whole frame fits the frame of the timeline it is placed in. |
| **Period** | The block of instances the two strides span: sliding it makes all the rest. |
| **Home position** | Position 0, Scale 100% and Rotation 0, for the Offset and for Contents. |
| **Join** | A point or edge of the art held to a mirror line, a turning point, or its own image in the next instance. Made when a snap to one of those is accepted and kept in the model, so both sides of a shared edge come from one line. |
| **Offset** | A move of all the instances together, set in the pattern: Position, Scale and Rotation in the pattern's own time. |
| **Contents** | The same move set on one pattern clip, in the clip's time. |
| **Bounds** | The edges of a pattern clip, which its contents fill. |
| **Still** | A pattern whose picture doesn't depend on time, and so one with no end. |
| **Coloring** | One of the sets of colors that instances take turns in ([Alternating colors](#alternating-colors)). |
| **Seam** | A line showing between two instances where the art should be unbroken. |
| **Coverage** | How much of a pixel a shape fills, from 0 to 1. Smooth edges are pixels of partial coverage. |
| **Mask layer** | A layer whose picture cuts another layer, in any timeline. |
| **Guide** | A line the person places in the viewer to snap to. |

So a layout places instances; each instance has a cell and fills a tile;
one or more instances make a period. On Grid a period is one instance,
on Pinwheel four, on Quarter Mirror eight, on Kaleidoscope twelve.

"The person" is whoever is using the app. "Copy" is kept for its
everyday sense, copying clips or files, and "repeat" is the plain verb.
Mirror Tile is an existing effect and keeps its name; it has nothing to
do with a Tile here. A **frame** is a timeline's rectangle; one picture
in time is a "frame of the video", "first frame" or "last frame". A
**pixel**, unsaid, is one of the timeline's at full size, whatever the
viewer's zoom or quality, and inside a pattern one of the pattern's; an
"output pixel" is one of the picture being drawn, half as many across at
Half. "Shift" is only ever the key. "Loop" alone is a value of After Its
End; the stretch of a timeline that playback goes round is always "loop
region", as in [loop-region.md](loop-region.md).

## What is there already

| Needed | Today | To do |
| --- | --- | --- |
| Shapes, text | Generators, as clips of their own | Nothing |
| Solid the size of the frame | A Rectangle starts at half the frame | [Solid](#solid) |
| Masks giving it a new shape | Path, Box and Ellipse Masks, Marquee, Lasso and Combined Mask work on shape clips | Their outline [isn't known](#issues-expected) to snap to |
| SVGs | Come in as sharp shape layers in their own colors; an SVG's own `<pattern>` is drawn black, its text left out | Nothing at first |
| Clips in the timeline | Copy and paste; V turns a clip off | Copying them into a new pattern in one go |
| Nested timelines | Any depth to 16, loops refused; drawn at the size they end up while every step inside is per pixel, else at their own frame and resampled | Patterns take part in it ([Drawing](#drawing-it)) |
| A layer masking another | **Not possible.** Matte cuts one clip with a picture dropped from the browser, which has no place, effects or keyframes in the timeline | [Layer masks](#layer-masks) |
| Snapping | Times snap in the timeline and Motion Designer (N). **Nothing snaps to a place in the viewer**, but the anchor to its own box | [Snapping](#snapping) |
| Guides | None; no rulers | [Snapping](#snapping) |
| Animated GIF | Plays, as a video | [Formats](#formats) |
| A clip past its end | Every clip ends; trims, filmstrips, transitions and nested time assume it | [After Its End](#on-the-timeline) |
| Repeating | Mirror Tile, an effect: squares only, of the finished picture, cut at its edges | [Drawing](#drawing-it) |

## What the person sees

### A pattern

A pattern is listed in the browser's Assets tab, under a heading of its
own after the shapes and text, and dragged from there onto any video layer. Inside, it is a
timeline with privileges:

- Its layers hold the **art**: anything a timeline takes, at its own
  times, frame for frame. Video on them plays in every instance. A shape
  copied in from another timeline goes on following the one there as that
  is edited, but for what was changed here ([browser.md](browser.md)).
- Its **cell** is drawn over the art with handles.
- It has settings a timeline doesn't: its [layout](#layouts), the cell's
  size and shape, and its Offset. All but the layout have keyframes, in
  the pattern's own time, and they loop with it.
- Its cell has a **Center**, a point of the pattern's frame, at first
  the middle. The cell sizes about it, and it is what lies in the middle
  of the bounds.
- Its canvas is the pattern's frame with the usual margin round it, made
  larger where the cell with that margin reaches past it. The Offset is
  applied after, to the instances, and moves neither cell nor canvas, so
  a scroll loses no art. Making the cell smaller therefore never loses
  art. Art outside the canvas isn't drawn, as in any timeline, and comes
  back when moved in. Stills and footage dropped in are fitted inside
  the cell, whole, not the frame.
- **It is fitted to the frame it is placed in**, as footage and nested
  timelines are ([viewer-handles.md](viewer-handles.md)). Inside, a
  pattern has pixels of its own, those of its frame. On a clip,
  everything in it is scaled by the largest amount at which the
  pattern's whole frame fits the timeline's: the smaller of the two
  widths' ratio and the two heights'. A cell 200 pixels wide in a 1080p
  pattern is 200 wide in a 1080p timeline and 400 in a 4K one, so it
  looks the same in both. This **fit** is a number in the geometry and
  not a scaling of a picture, so paths and large stills are as sharp at
  4K as at 1080p. It scales the art, cells and Offset, and the distances
  in effects inside, a blur's radius for one. It doesn't letterbox: the
  bounds are filled whatever the two frames' proportions. The pattern's
  frame also sets the canvas, the size of a new Solid, and the first
  cell, a quarter of its width and height.

A pattern, or a timeline nested in one, is **still** when its picture
doesn't depend on time. That is so when no layer has keyframes, the cell
and Offset have none, no clip holds video, sound, an effect or generator
that reads time, or a keyframed mask, every picture clip lasts from the
pattern's first frame to its last, and every timeline and pattern inside
it is still. So a shape that starts or ends partway makes the pattern
animated. A pattern of a single frame is still whatever is in it: it has
one picture. Shapes, text and stills added to a pattern take its whole
length, and while it is still, changing the length of the pattern
changes theirs. A still pattern has no end, as a shape has none. Which
effects read time is something each has to declare, as each declares now
whether it depends on pixel size (`dependsOnPixelSize`); one that
doesn't say counts as reading it.

Used twice, it is one pattern: a change to it shows in both pattern
clips, as for any timeline. Duplicate makes another pattern to vary.

### Three places to animate

Each works on what the one before made, and none changes another's
keyframes:

| Where | What moves | Set in |
| --- | --- | --- |
| **Inside the pattern** | Any of the art, in every instance at once; the cell; or the Offset | The designer |
| **Contents**, on the pattern clip | The contents, within the clip's bounds, which stay put | The clip's Pattern settings |
| **The pattern clip** | The clip with its bounds: Transform, effects, masks, transitions | The clip's effect stack, as footage |

So a scroll can be made in the designer, where every pattern clip has
it, or in one clip's Contents, or both, which add up. Moving the clip
instead carries its bounds into view, as moving footage does.

**Loops in one click.** **Add a Loop**, with the Offset's settings,
scrolls the pattern left, right, up or down until it looks as it did, or
turns it once either way, at a steady speed over the whole of its
Duration (`PatternLoop`). A pattern of one frame is given a second. The
scroll is the shortest that goes straight that way, as the Offset has
the pattern scaled and turned: two rows down on Brick, whose stride goes
aslant. Where none does, as with most Leans, it is the stride nearest
to it. The last keyframe is at the pattern's end, a frame after the last
one shown, or that picture would be there twice; when Duration is
changed it goes with the end, as any of the cell's or the Offset's there
does, unless another keyframe is in its way. Trimming the art instead
leaves it. A scroll takes the place of Position's keyframes and a turn
of Rotation's, so there can be one of each; **Stop Moving** takes all
the Offset's away. The viewer goes over to Pattern, since the other
views leave the Offset out. With Follow Art on each frame has strides of
its own, so only turns are allowed.

**A scroll goes on looping** when the cell, the layout, the colorings or
the Offset's Scale or Rotation change: whoever changes them, its last
keyframe is moved to where the pattern looks as it does at the first, the
same way and as many times over (`PatternSetup.keepLooping`, from
`editPattern`). Moving the first keyframe moves the last with it. Nothing
says in the file that a scroll is a loop: it is one if it ends on a whole
loop before the change, so older projects' are kept too, and one whose
last keyframe is set by hand to anything else is left alone. Keyframes
between the two stay where they are. The scroll goes by the cell as it is
in the first frame.

With Offset and Contents both at their home position, the home
instance's cell is centered in the bounds. Size grows the bounds about
that center, so a Size keyframe never slides the pattern.

### On the timeline

The clip's **Pattern** group in the inspector, whose keyframes are the
effects panel's as for shapes and text, pinned above the stack:

- **Size** of its bounds, resized rather than scaled, as a Solid is: a
  larger one shows more of the pattern, not a bigger one. Until it is
  set it is the timeline's frame, and follows it if that is changed, as
  the fit does. Once set it is a number of the timeline's pixels and
  stays; **Fit to Frame** in its menu clears it.
- **Contents**: Position, Scale and Rotation, on top of the fit, so 100%
  is the pattern as fitted. **Actual Size** in the menu sets the Scale
  that undoes the fit, 50% for a 1080p pattern in a 4K timeline, for
  matching a pattern to art measured in pixels. Position is in the
  timeline's pixels or in **strides**. Strides are measured before
  Contents' own Scale and Rotation, and are those of the frame being
  drawn, so they stay true where the cell is keyframed or follows the
  art: a position of 1.5 strides is halfway between two instances
  whatever their size. Moved by a whole number of strides a pattern
  looks as it did, so a scroll set that way loops exactly, and it is
  unchanged when the timeline's frame is, which a position in pixels
  isn't. Where the pattern has colorings, the unit is a stride of the
  colored pattern: two cells on a two-color checkerboard. The group is
  closed at first, and its handle in the viewer is dashed, so it isn't
  taken for Transform's.
- **After Its End**: Loop (the default), Hold or Stop. A still pattern
  has no end and doesn't show this. Under Loop, sound inside the pattern
  loops with it; under Hold and Stop it is silent after the end. A
  transition inside the pattern doesn't reach across the loop: one at
  its end plays out there, as at the end of any timeline. Contents'
  keyframes count in the clip's time and run on through a loop. Speed
  works on the pattern's time, keyframed or reversed as on footage, and
  the pattern's time is what is looped or held: reversed past its start,
  Loop goes on from its end, Hold keeps its first frame and Stop shows
  nothing. A clip at twice the speed loops twice as often, while
  Contents keep to the clip's own time. A pattern that becomes animated,
  or still, leaves its clips the lengths they have; one that gains an
  end loops unless told otherwise. Animated pictures brought in as video
  have the same setting, with the same three values.
- **Edit in Pattern Designer**, which double-clicking the clip does too.

A still pattern dragged in takes the length a shape does. Everything
else is footage's: trims, speed, transitions, blending, grading,
keyframes, copying, and masking or being [a mask](#layer-masks).

**Thumbnails.** The browser shows a pattern's first frame, finished, in
bounds the size of the pattern's frame, or of its cell where that is
larger. A clip's filmstrip shows the finished pattern; in a loop the
pictures are made once and a mark shows each restart; after Hold the
last picture repeats, after Stop the strip is empty. A still clip
repeats its one picture.

**Between projects.** Copy and paste brings the clip's settings, the
pattern, every timeline and pattern it uses, and the media its clips
reference (`PasteSources`). At the next save, media inside the other
project's package is copied into this one's, and media that project
referenced in place stays where it is, as for any pasted clip. A mask on
the clip's layer stays behind, since it belongs to the layer. Paste
never overwrites anything the project already has, and that is asked of
each pattern, nested timeline and media file by itself: where the two
versions differ the project's is used, one note names all that did, and
**Paste as New Pattern** brings the others in beside them. The copy
carries the whole timeline, so whether it has changed is asked by
comparing the two (`==`, which leaves out the edit count in
`Timeline.version`), along with the timelines inside them. A paste keeps
the IDs of the media it brings, so an unchanged pattern compares equal
in both projects. Timelines are told apart by ID and may share a name,
so a paste leaves names alone; Paste as New Pattern makes new IDs for
the pattern and for every timeline and pattern in it, so the two share
nothing but media, and adds a number to the name so the two can be told
apart in the browser. Dragging between projects is refused with a note
to copy and paste, because the app's drags carry only IDs and times,
which mean nothing to a project without the item.

### The designer

It opens from a pattern in the browser or on the timeline, or from:

- **New Pattern** (Generators, the New Shape menu, the Design menu): an
  empty one, its defaults those of the open timeline, with one Cut to
  Cell background layer and one layer for art. It lasts **one frame**
  (`PatternSetup.length`) until it has art, and shapes, text and stills
  put in it last that long too. **Duration**, in frames, comes first in
  its settings and larger than the rest, and changes it, whether the
  pattern is still or animated: what reaches its end and has no end of
  its own is made longer or shorter with it (`setLength(ofPattern:to:)`).
  With art, a pattern is as long as its art, so a shorter loop of
  footage has no gap at its end, and where footage ends it Duration is
  only shown. A pattern saved without a length lasts a second, as new
  ones did.
  While it is one frame (`Timeline.isOnePicture`) there is no time to
  show: its timeline has no ruler, loop or sections row, and the
  designer's strip no transport or Show Last Frame. The frame fills the
  timeline's width (`TimelineViewport`), with no zoom, and its clips have
  no edges to trim and nothing to retime, loop or nudge (`hasNoTime`):
  they only move between layers, one clip to each. What was turned on
  comes back with the second frame. With a keyframe anywhere in it, a
  button by Duration makes it a second long (`framesToOffer`).

  **Starters.** While it is empty, **Start With** in its settings has six
  to click: Dots, Polka Dots, Stripes, Checks, Bricks and Halftone
  (`PatternStarter`). One sets the layout and the cell, putting back an
  Offset already set, and puts a Solid on the Background layer and one
  clip of shapes above it, all ordinary and one step to undo. Checks is
  one square in a Brick cell, so changing it changes them all. The group
  is gone once there is a clip.
- **New Pattern from Clips** in the menu of selected clips: they are
  copied in, separate from then on, with **Hide Originals** to turn off
  the ones they came from. The copies keep their times relative to one
  another, slid so the earliest starts at zero. The pattern takes the
  timeline's frame, so a clip's Transform means what it did. The lowest
  layer becomes Cut to Cell, the rest Overhangs. Adjustment clips come
  along, and transitions whose clips both do, or that have only the one;
  clips of sound alone don't. Fit Cell to Art is run once on the result,
  so nothing overhangs until the person makes the cell smaller or moves
  art over its edge.

**Layout** opens a gallery of every layout, each drawn with the
pattern's own art as picking it would leave it (`PatternLayoutGallery`),
one after another. Until its own is drawn, and in a pattern with no art,
a tile shows the layout's mirror lines and turning points.

The designer is a **mode of the window**. The card (`DraftCard`) along
the bottom holds the pattern's own timeline, with its settings and
their keyframes beside it, in place of the editor's timeline. The
viewer, browser (its Assets tab alone, as nothing in the others can go in
a pattern), inspector and effects panel stay lit and work on the pattern;
the editor's transport, timeline tools and project-wide menus are dimmed. What is live is a set of panels the mode names, not a
rectangle given to the card.

Its timeline has a **Video area only**. A pattern shows and plays none
of the project's music, sound alone can't be put in it, and the sound of
a video in it can't be detached. One that has sound clips from before
that was so keeps its Sound area until they are deleted.

The card looks like the other designers': the same grip, title and close
button along its rounded top (`DraftCardGrip`), the same strip under
them, and the same Undo, Redo, Cancel and Done (`DraftCardFooter`). The
grip drags the height of the timeline, whose place it takes.

It opens on **black**: until the pattern's own picture is ready, or for
as long as it has no art, the viewer is black and not on the last frame
of the timeline before (`PlaybackModel.isBlackedOut`). The external
display follows it.

Along the top: play and step; **View** (Art, Art with Neighbors,
Pattern); snapping; Fit Cell to Art; Check; Cancel and Done. **Art with
Neighbors** is the default: the home instance at full strength and those
around it dimmed, changing as it is dragged, drawn by the same rules and
in the same order as the finished pattern, so what wins an overlap there
wins in the pattern. Pattern shows it finished, drawn exactly as a
pattern clip is whose bounds are the pattern's frame and whose Contents
are at their home position. The cell's handles show when nothing is
selected, and a selected clip's when one is. The Offset shows in the
Pattern view only, where its handle is. So do [ripples](pattern-ripples.md#in-the-designer),
with a **Show Ripple** switch. The neighbors are dimmed after
the picture is put together, each pixel by the share the home instance
doesn't have, so dimming never opens a seam. **Show Last Frame** puts
the last frame beside the first, for judging a loop.

### Undo, Done and Cancel

The designer changes the pattern and nothing else: no pattern clip and
no timeline that uses it. That makes each of them simple:

- **Undo and Redo** go through the designer's own steps, in an
  `UndoManager` of the session's own that the Edit menu follows; with no
  step to undo, Undo is dimmed.
- **Done** keeps the pattern in the project. In the editor's history it
  is one step, "Edit Pattern" or "New Pattern". The window goes back to
  the timeline it showed; when that has no clip of the pattern, the
  browser switches to its Assets tab with the pattern picked and
  scrolled to (`PatternDesignController.toReveal`), ready to drag in. If the pattern's length
  changed, pattern clips keep their trims and After Its End covers the
  rest.
- **Cancel** puts the pattern back as it was, from a deep copy of the
  timeline and its `PatternSetup` taken when the session opened; for a
  new one it leaves none.
- **The one exception**: files imported during the session stay in the
  library, since the browser is live. The Edit menu follows the session,
  so an import can't be undone with ⌘Z until the designer closes, though
  it can be removed in the browser. On closing, by Done or by Cancel,
  all that changed outside the pattern is recorded as one step, before
  the pattern's own, as the existing designers do
  (`ProjectHistory.endDesigner`).
- Any other window showing a timeline that uses the pattern shows the
  draft while the session is open. There is one pattern. They redraw
  what uses it once edits settle, as thumbnails do, not on every
  movement of a drag.
- **The pattern is locked** while the session is open
  (`ProjectState.lock` learns to lock a timeline): another window can't
  edit it, rename it, delete it, change its rate, or delete, replace or
  reimport a media file its clips use. In the designer's own window the
  pattern is refused deletion too, and a change of its name, frame size,
  rate or color space made in the live browser is a step of the session.
  Its clips on other timelines stay editable.
- What does touch the timeline happens outside the session. New Pattern
  from Clips, with the originals' hiding and the detaching of their
  sound, is one ordinary step made before the designer opens, so Cancel
  leaves that pattern as first made and ⌘Z takes the step back. A new
  pattern is placed by dragging it in after Done; the draft is never
  placed.

### Layouts

The layout places the instances, and so decides what shapes the cell can
have. A cell that would leave gaps can't be set: handles and fields
change only what is free.

The table of symmetries (`PatternGeometry`) gives each of the 17 its two
strides, the turns and flips within a period, and the cells it allows:
a cell holds one instance, so where mirrors cross it can only be the
shape they enclose, and no turning point can lie inside it. Several
groups allow more than one shape; at first each layout offers one, the
one named here. The cells below are what the table yields, written out
for the reader, not a second source:

| Layout | Cell | Free | Group |
| --- | --- | --- | --- |
| Grid (also Brick, Half Drop) | Any parallelogram | Width, Height, Stagger with its axis, Lean | p1 |
| Half Turn | Any parallelogram | Width, Height, Stagger with its axis, Lean | p2 |
| Hexagon | Upright hexagon, even about its middle | Width, Height, Point | p1 |
| Hexagon Half Turn | The same | Width, Height, Point | p2 |
| Mirror | Rectangle: left and right are mirrors, top and bottom slide | Width, Height | pm |
| Glide | Rectangle: left and right slide; the cell above and below is flipped left to right, a glide along an upright axis through the cell's middle | Width, Height | pg |
| Mirror and Glide | Rectangle: left and right are mirrors; the cell above and below is flipped left to right, a glide along the upright axis | Width, Height | cm |
| Double Mirror | Rectangle: four mirrors | Width, Height | pmm |
| Mirror and Turn | Rectangle: left and right are mirrors, top and bottom turn about their middles | Width, Height | pmg |
| Double Glide | Rectangle: the cells above and below are flipped left to right, those beside it top to bottom; the glide axes cross in the cell's middle and the turning points are its corners | Width, Height | pgg |
| Three Mirrors | Rectangle: three mirrors, the fourth side turns about its middle | Width, Height | cmm |
| Pinwheel, Quarter Mirror | Square | Size | p4, p4g |
| Square Kaleidoscope | Right triangle, two equal sides | Size | p4m |
| Three Turn | Regular hexagon | Size | p3 |
| Six Turn, Triangle Mirror | Equilateral triangle | Size | p6, p3m1 |
| Three Turn and Mirror | Triangle of 30°, 30°, 120° | Size | p31m |
| Kaleidoscope | Triangle of 30°, 60°, 90° | Size | p6m |

The cells and what their sides do are enough to build each layout: the
moves that carry a cell to its neighbors, combined, give all the
instances. Built so, with uneven values for what is free, every row puts
each of 40,000 random points in exactly one instance, gives the group
named, has as many cells to a period as that group has moves, and has no
turning point inside a cell.

Brick and Half Drop aren't layouts of their own but names for Grid at a
row and a column Stagger of 50%. Picking one sets those numbers, Grid is
what is saved, and the menu shows the name the numbers match now, else
Grid. That is why Stagger can be keyframed from one to the other while
the layout can't.

Down is positive, as everywhere in a frame: Stagger slides each row
right of the one above it, or each column down from the one to its left,
and Lean moves the foot of the cell right. The **Center** of a triangle
is its center of mass. `PatternTable` is the table, `PatternGeometry`
answers from it.

Lean is measured from upright, so 30° with the matching height gives a
cell with 60° corners, and Grid the lattice of the hexagonal layouts.
Stagger and Lean may both be set. With rows staggered, one stride is the
cell's width and the other its height with the two shifts added; with
columns staggered, the first stride has the Stagger's shift. Grid's
strides are always those, as set, so two settings that happen to give
the same lattice still have strides of their own, and what is counted in
strides, colorings included, goes by them.

**Size** is the length of a cell's side: of the square, the regular
hexagon and the equilateral triangle; one of the two equal sides of
p4m's triangle, the long side of p31m's, and the longer of the two sides
at the right angle of p6m's. The strides of the other layouts, with W
and H the cell's Width and Height, P the height of the Hexagon's slanted
top, S its Size, and across and down written as a pair:

| Layout | Strides |
| --- | --- |
| Half Turn | (W, 0) and twice the height with the Lean's shift twice and the Stagger's once, for staggered rows |
| Hexagon | (W, 0) and (W/2, H − P) |
| Hexagon Half Turn | (W, 0) and (0, 2(H − P)) |
| Mirror | (2W, 0) and (0, H) |
| Glide | (W, 0) and (0, 2H) |
| Mirror and Glide | (W, H) and (−W, H) |
| Double Mirror, Mirror and Turn, Double Glide | (2W, 0) and (0, 2H) |
| Three Mirrors | (2W, H) and (0, 2H), its left side the mirror |
| Pinwheel, p4m | (2S, 0) and (0, 2S) |
| Quarter Mirror | (2S, 2S) and (−2S, 2S) |
| Three Turn | Two of length 3S, 60° apart |
| Six Turn, Triangle Mirror | Two of length √3 S, 60° apart |
| p31m | Two of length S, 60° apart |
| Kaleidoscope | Two of length 2S, 60° apart |

The hexagon's Point is how much of its height the slanted top takes; a
quarter makes it regular when the width suits. Hexagons that lean aren't
offered at first. p4m has mirrors on every side of its triangle and so
no square cell; p4g has them on two sides of its square, the other two
meeting at a turning point. The menu shows a small picture of each
layout with its mirror lines and turning points drawn in, since those
are what limit the art.

### Sizing the cell to the art

- **Handles** on the cell's corners and edges, which snap to the art. On
  a layout with one free Size, a corner resizes the whole cell; Shift
  there has nothing to free and does nothing.
- **Fit Cell to Art** makes the cell the smallest of the layout's shape
  that holds the art plus Spacing, and moves its Center to the art's; no
  clip is moved, and says when the layout's free values couldn't make it
  exact (a Size layout fits the larger side). All the art counts, so
  nothing overhangs a cell just fitted; a Spacing below zero fits it
  smaller, for art meant to overhang. The art is that of the layers that
  overhang; a layer cut to the cell is a background, which fills
  whatever cell it is given, and counts only where every layer is one.
- **Follow Art** does the same for every frame, from the art as it is in
  that frame, in place of keyframes on the cell. It sizes the cell and
  leaves the Center, or art moving across would seem to stand still. The
  file and scripts hold the setting, not the sizes it gives. During a
  drag the cell is held still, so the art snaps to a cell that doesn't
  move under it; the cell follows when the drag ends. Art with a Join is
  left out of what it measures, since that art follows the layout and
  the two would chase each other; with nothing else to measure, Follow
  Art isn't offered.
- **The art reshapes the cell into a tile.** Each layer is **Cut to
  Cell** (a background) or **Overhangs** (the default for art). Art that
  overhangs one edge pushes the tile out there, and in on the matching
  side, as the cut-and-slide way of making an Escher tile by hand does.
  The cell itself stays plain, with its handles; the tile is drawn over
  it as an outline.

That last needs no solving. With the cell `C`, the home instance's art
`A` on the layers set to Overhangs, inside the cell and out, and the
same art in every other instance `gA`, the tile is

    (C − every gA) ∪ A

Tiles of this shape fit together exactly, in every layout, so long as
`A` doesn't overlap any `gA`, its own slide by a stride included. Art
that lands exactly on its own image, a circle on a turning point, isn't
an overlap, since the two are the same picture. Art of different layers
may overlap freely; only an instance over another is meant. Where art
does overlap its image, it is hatched and reported by Check, and the
instance drawn later wins: instances are drawn in the order the table
gives, later over earlier, and across the period's edge in the same
order continued, so the rule is the same in every view and in the
finished pattern. Two consequences: art can't cross a mirror line, since
it would meet its own reflection there, so those edges of a tile stay
straight; nor can it cover a point the layout turns about, unless it is
the same after the turn. It can cross a glide axis, since its glided
image lies further along. To draw an edge by hand, draw a shape across
it with the pen.

**Joins.** When a snap to a mirror line, a turning point, or the art's
own image in the next instance is accepted, the model keeps it as a
Join, not as a number: this point lies on that line; this edge is the
image of that one. The geometry then makes both sides of a shared edge
from one line in the lattice's own coordinates, so they agree to the
bit, which the [fill rule](#no-seams) needs. A Join comes after
keyframes: the point goes where its keyframes and the art's own movement
put it, and is then brought onto its line by the shortest way, so it
slides along a mirror line that moves. Where two edges are joined, one
is the source, with whatever keyframes it has, and the other is worked
out from it. A point may have two Joins, and
is then where their lines cross; a third, or a second whose line never
crosses the first, isn't made and the snap is only a snap. The arrow
keys slide a joined point along its line and don't release it. A Join is
released by dragging the point away with snapping lifted, or from the
point's menu; the lane of a joined point says that a Join has the last
word.

**Matching points on the edges.** While the pen draws with snapping on,
each point on the cell's edge shows again, fainter, wherever the layout
has it on the edge: straight across on Grid, shifted on Brick, turned on
the layouts that turn. The faint one's handles move with the ones being
pulled. A click on it, or ⇧Return, places a real point there with a Join
to the first. That Join **links their handles** too: each is the other's
image, so dragging either moves both, and a line that leaves one side of
the cell comes in at the other without a kink. The path's order can't be
guessed, so nothing is placed until it is asked for. Option-dragging a
handle moves it alone, as it does in an ease point's pair, and unlinks
the two; a click on the last point, which takes its out handle away,
does as well. The points stay joined. Where a whole stretch is another's
image, that says what its curve is, linked or not. A point on a mirror
line is its own image, so it has no match to show. A Join made with the
arrow doesn't link handles, since both points have a shape already; the
point's Link Handles does.

A Join has to name a point for good, and a path's points are known today
only by their number, which adding or removing one changes. So the
points of a path with a Join get IDs of their own, kept through edits
and in the file. A whole piece of art, dragged onto a line or its own
image, is held by its Position in the same way. Moving or trimming a clip
keeps its Joins, and splitting one gives them to both halves, which are
where it was. A duplicated or pasted clip starts without Joins; a copy
of the whole pattern keeps them, between its own paths. Another layout has other lines, so
picking one releases them all, and says so. **Two paths** can be joined as one
can to itself: a point dragged or drawn onto the image of another path's,
in a neighboring instance, on this layer or another, is held to it, and
a drag of either moves both. So an outline can leave one side of the cell
as one path and come in at the other as the next, and the pen shows the
other paths' points on the edges faintly too. Each may hold a point of
the other. Points that meet inside one cell have no Join, nor do other
**pieces of art that meet**: those are snaps, and Check finds what opens
between them. Art that only happens to lie near such a line, with no
Join, is drawn where it is, and Check reports the gap or overlap as it
would any other.

The tile's outline is for the eye, for snapping and for Check; the
drawing never needs it. It is found from paths for vector art and for
the rest from where alpha is a half or more, which puts a smoothed or
feathered edge in its middle, cached, and made as a drag ends or in the
background at low priority, never on the render path.

A tile made from any drawing fits its neighbors, but mostly by way of
the background round the art. Few drawings fill the plane by themselves,
and finding the nearest one that does is [not in this
plan](#not-in-this-plan).

### Over time

- The cell's Width, Height, Stagger, Lean and Center, the Offset's
  Position, Scale and Rotation, and the clip's Contents, are keyframed,
  with lanes, eases and the graph editor. Spacing isn't: it is a setting
  of Fit Cell to Art and Follow Art.
- The art's outline is taken each frame, so the tile changes shape as
  the art does. A Join holds at every frame.
- The layout itself is a choice and can't be keyframed. Grid, Brick and
  Half Drop differ only in the cell's numbers, so keyframing Stagger and
  Lean does blend one into another.
- **Check** looks through the pattern for gaps and overlaps and goes to
  the next frame with one, since art snapped at two keyframes without a
  Join can part between them. It looks at every frame of vector layers,
  and at keyframes and every eighth frame of footage, whose outline
  costs more. It runs in the background, below playback.

### Handles and keys

Shift gives a drag its other way of working, and Option moves finer, as
on the app's other handles. What the other way is depends on the plain
one: a Size that is free by itself keeps its proportions, a Scale that
keeps them is freed. Shift's round values for Stagger, Lean and Rotation
are part of the handle, not snapping, so N doesn't affect them. Command
lifts snapping for the drag, which is new: the timeline's snapping has
no key to hold, and Option, which stops the anchor catching on its box,
already means finer. Command lifts snapping when it is pressed with the
drag under way. Held as the press begins it keeps the meanings it has:
with the arrow it adds a path's point to those picked, and with the pen
it is the arrow for as long as it is held ([pen-tool.md](pen-tool.md)).
Pressed while the pen is drawing, it lifts snapping, and the pen becomes
the arrow only once the drag ends. A drag begun with it held snaps as
any other, until Command is let go and pressed again. Letting go of
Command brings snapping back within the same drag. Cells and Solids size
from their center, so there is no "from center" modifier.

| Handle | Drag | Shift | Option |
| --- | --- | --- | --- |
| Cell corner | Width and Height | Keeps the proportions; on a Size layout, nothing | Nothing |
| Cell edge | Width or Height | — | Nothing |
| Cell Stagger, Lean | The one value | Round values: 0, 25, 50% or 0°, 15°, 30°, 45° | Finer |
| Offset, Contents | Position | Along an axis or a stride, whichever is nearer the drag | Finer |
| Scale corner, either move | Scale | Frees the proportions | Nothing |
| Rotation ring, either move | Rotation | Steps of 15° | Nothing |
| Solid corner, edge | Size | Keeps the proportions | Nothing |

Option does nothing on a size, Scale or Rotation, as on a clip's own
handles ([viewer-handles.md](viewer-handles.md)).

Offset scales and turns about the center of the home instance's cell,
Contents about the center of the bounds.

The arrow keys move the selected handle by a pixel, left and right for
the Width, up and down for the Height, either for a Size; with Shift by
ten, with Option by a tenth. On Scale they go by 1%, 10% and 0.1%, on
Rotation by 1°, 15° and 0.1°, as on a clip. They never snap: snapping is
for drags, so a nudge of one pixel is always possible without touching
N.

## No seams

The first requirement of the drawing: **where the art covers the plane,
the pattern is opaque at every pixel**, in every layout, at any size,
turn, fraction of a pixel and moment of a scroll, in the viewer at every
quality and in exports. Nothing is built on the drawing until it is so.

A seam comes of smoothing two edges apart. Each half covers a pixel, and
one drawn over the other covers three quarters of it, so a quarter of
what is behind shows as a hairline. Hiding that by growing every
instance a pixel would blur or double the art. Instead, no such edges
are made:

1. **Cells have no edges to smooth.** A layer Cut to Cell is put
   together in one of two ways. **Paths** are cut to the cell as paths,
   once, and then joined across all the instances as in point 3, so what
   shared edges there were are inside one shape. It makes no difference
   whether the art ended on the cell's edge, as a Solid fitted to it
   does, or ran past it. **Pictures** are drawn uncut, past the cell,
   and each output pixel is worked out once, by one program that knows
   which instance has each point: a pixel wholly in one instance is that
   instance's, and any other is the average of several points in it,
   each belonging to exactly one instance. With 16 or 64 points the
   shares are whole sixteenths or sixty-fourths, which 32-bit float adds
   up to exactly 1. Nothing is drawn over anything, so the "over" rule,
   by which two halves cover three quarters, never applies.
2. **Overhanging art is drawn whole**, over the neighboring instances,
   so there is no edge at the cell to see.
3. **Art that meets itself edge to edge** in the next instance (a Solid
   the size of its cell, a puzzle shape from an SVG) is the hard case. A
   Join makes both sides one edge in lattice coordinates, so the two
   instances' edges are the same line and not two lines a few ulps
   apart, which a translation by a float stride or a turn of 60° would
   otherwise leave them. Then either of two fills closes it, and the
   [spike](#building-it) picks: **a union fill**, in which the path of
   every instance within the picture is joined into one `CGPath` and
   filled once with the nonzero rule, so coverage is of the union and
   not the sum of the parts, and overlaps don't double ([Filling
   paths](#drawing-it) has its conditions); or a Metal fill in which
   both sides are filled from the same edge equation with the same tie
   rule, as a GPU fills two triangles on one edge. The union fill is
   tried first because it is the renderer the app already has. Two
   subpaths of different fills meeting inside one shape smooth apart
   today, as a shape clip, and are not made worse here. A picture that
   ends on the cell's edge, or at a Join, has its outermost pixels
   carried on past it, since scaling would fade it: as far as is read on
   a Cut to Cell layer, where the neighbor's points are never taken from
   it, and by one output pixel where it overhangs. That goes for
   footage, stills, and paths that had to become pictures first. Any
   other edge of theirs is smoothed and shows what is behind, so footage
   smaller than its cell has a plain edge and not a smear.
4. **The pattern goes on past every edge.** Nothing is read from beyond
   an instance, or beyond the bounds, that isn't drawn there. An effect
   inside a pattern that reads around a pixel, a blur or glow, reads the
   instances around it, so a cut background blurs into its neighbors and
   not into nothing ([Effects inside a
   pattern](#effects-inside-a-pattern)).
5. **Nothing is rounded to whole pixels.** A hexagon's height never is
   one, and rounding would make a gap in one row and an overlap in the
   next. Snapped art keeps its fraction, or its Join.
6. **It is drawn once, at its final size and angle in its own
   timeline.** Offset, Contents and the clip's Transform join the
   pattern's geometry, as a shape's Transform does, and the instances
   are drawn in that orientation onto the timeline's pixels. There is
   one resampling, never two. That holds in a nested timeline too: the
   compositor hands a nested timeline's move down to each layer inside
   (`GroupDraw.pushesTransforms`), so a pattern clip there takes the
   outer move into its geometry and is drawn at the root's pixels. Where
   a step inside depends on pixel size, a blur say, the nested timeline
   is drawn at its own frame and resampled; opaque stays opaque through
   that, but for the smoothed edge of the nested timeline's own frame,
   which it has with footage too, and only sharpness is lost. Of the
   clip's own stack, the Transforms that come before any other effect
   join the geometry. One further down works on the finished picture, as
   the order of the stack asks and as on every other clip.
7. **Sums are finished in 32-bit float** before a pixel is stored,
   however the pictures are kept, so an average of opaque samples can't
   round down. A color split and added up again may differ in its last
   bit; the test for a flat color is that it is unchanged once rounded
   to the output's format. The test of a seam is that alpha is the
   largest value the output's format holds. The pattern's stage writes
   half floats, as the compositor's pictures are, but both ways of
   putting a layer together give 1 in 32-bit float already, so the test
   doesn't lean on rounding.

A feathered or see-through edge is still see-through: the person asked
for it. Check tells the two apart and names the layer. Frame blending
and motion blur, where the app has them, take their sub-frame samples by
the same rules.

The **spike** is a small trial, thrown away afterwards, built first to
answer what can't be settled on paper ([step 1](#building-it)). What was
tried ahead of it is given with its numbers under
[Drawing](#drawing-it); what is left is gradients, footage, slower
machines and the compositor itself.

## Layer masks

Built; see [layer-masks.md](layer-masks.md). In short: a video layer can
be masked by the layer above or by any other video layer, by its alpha
or luma, inverted or not. Both uses of a pattern follow. Under a layer
with a mask, it shows through the hole. Used as a mask, it cuts what it
masks to the shapes of its art, one video running on across all the
instances.

An opaque pattern clip covers everything, so as a mask it wants Luma;
one with gaps wants Alpha. The menu picks Luma when every clip on the
mask layer is plainly opaque, by its settings alone: a Solid with no
effects is so now, and a pattern with such a Solid on a Cut to Cell
layer that covers its cell will be, with pattern clips. Dark shapes on a
Solid background therefore start on Luma and cut little; Inverted Luma
is the one that cuts to them.

## Snapping

For the viewer everywhere, not only here; the designer adds targets.
Built as step 5 but for what the designer adds, and described in
[viewer-handles.md](viewer-handles.md#snapping). `SpatialSnapping` already
takes the group elements (`SnapImage`) and says which features met, for a
Join.

- **What moves**: the corners, edges, edge middles and center of the box
  being moved or resized, as it is turned, a path's points, and the
  cell's own handles.
- **What it snaps to**: the same places on the frame and on other
  visible layers; guides; and in the designer the cell, the art in
  **neighboring instances**, and the layout's mirror lines and turning
  points.
- **The Offset and Contents** move by the middle of the home cell. It
  catches on the frame and guides as anything does, on its home
  position, and on the places **whole strides** from there, where the
  pattern looks as it does at home, so that a move keyframed from one to
  another loops. Those are left out where cells are under 40 points apart
  on screen: the drag would only jump from one to the next. Scaling
  catches by the corner dragged. Shift has a line of its own to keep to,
  so with it nothing is caught.
- **Guides** are new: dragged out from the viewer's edges, saved with
  the timeline, hidden and shown from the View menu, removed by dragging
  them off. In a pattern they are placed in its frame, as anywhere, and
  don't move when the cell is resized. No rulers at first.
- **The dragged art's own images** move with it, so they can't be
  gathered as fixed targets. Let `f` and `h` be features of the dragged
  art, the same one or two, `d` the drag, and `g` a move of the layout
  whose turn or flip alone is `R`. They meet when `f + d = g(h + d)`, so
  `(I − R)d = gh − f`. For a turn that is one point. For a mirror or a
  glide `I − R` has rank one: `d` across the line is fixed and along it
  is free, so there is a line to snap to if `gh − f` has nothing along
  the line (less than a hundredth of a pixel), and otherwise the two
  never meet. A feature and its own image always meet at a mirror and
  never across a glide; two different features may do either. For a
  slide `R` is `I` and `d` drops out: the art and its slid image move
  together, and no drag of the whole brings them nearer. What closes a
  gap across a slide is moving one part against the rest, by resizing or
  by a single point or edge, and then the image of the part that stays
  is a fixed target like any other. `SpatialSnapping` takes the group
  elements as inputs, not points worked out from them. Art meeting
  itself in the next instance is what closes a gap, so it wins ties, and
  an accepted snap of this kind makes a Join.
- **Lines at any angle**, for hexagons and leaning cells: a point wins
  over a line when both are in reach, and two lines that cross make a
  point.
- It catches within 8 points on screen at any zoom, the anchor's own
  constant, measured straight to a point and square to a line, and draws
  the line it caught on with what it is ("Edge of Leaf, next instance").
- Playback is stopped and the playhead stays during a drag, so targets
  taken from footage don't go stale.
- **One switch.** Snapping is one state for the app, shown by a magnet
  button and toggled by **N** in whichever panel has the keys, except
  while text is typed; pressing **Command** [during a
  drag](#handles-and-keys) lifts it while it is held. It is the
  preference the timeline and the graph editors' loop bars read already
  (`Preferences.snapping`), kept for the app rather than in a project,
  so N never depends on which panel was clicked last.

`SpatialSnapping` (`Model/ViewerHandles`) is a plain function from the
moving features, the targets, the group elements and the reach to a
correction, so it is tested without a view. The reach is given in the
timeline's pixels, worked out from the viewer's zoom. Fixed targets are
gathered once, as a drag begins, and only from what is in view, the
nearest first, up to a thousand; an instance of a detailed path gives
its corners and not every point.

## Solid

`EffectKind.solid`, a generator with a Color and a Size that starts at
the timeline's frame, which is set in the inspector and by the handles.
Its place is Transform's Position: it has none of its own. Size is apart
from Transform's Scale, so a mask on it keeps its shape when Size
changes, which is what it is for. It keeps its size if the timeline's
frame is changed later, and has **Fit to Frame** in its menu. Rectangle
stays, for corners and strokes.

## Formats

Built as step 3, and described in [graphic-layers.md](graphic-layers.md)
("PDF and Illustrator files" and "Animated pictures"): animated GIF, PNG,
WebP and HEICS files are videos, through a ProRes 4444 movie, chosen over
reading them in place by measuring both; `.apng` is read by its extension;
PDF pages, and Illustrator files that hold one, are stills; EPS and other
Illustrator files are refused with what to save instead.

Step 4 gave these videos **After Its End**, and stills brought in before
**Reimport as Video**, described there too.

Checked on macOS 27.3 only. What ImageIO makes of animated WebP, HEICS and
`.apng` differs by version, so the tests are to be run on the lowest macOS
the app runs on before this ships.

Left for later steps:

- In a pattern, a PDF is drawn once a frame at twice the size of an
  instance, and sampled from that (steps 7 and 9). As paths, like SVG,
  later.
- JPEG XL, AVIF, PSD, EXR and TGA are readable as stills already.

## Drawing it

A pattern clip is a group (`GroupDraw`) that knows its pattern, drawn by
code of its own: pictures (footage, stills, layers with effects) are
placed by Metal, and paths are filled (see Filling paths, below) by
whichever way the spike picks, Core Graphics being tried first. In
order: the art; its instances; the Offset; the fit to the timeline's
frame; the clip's Contents; the clip's Transform, taken from the stack;
the clip's bounds, cut in that final space; then the rest of its stack,
transitions and the layer mask.

**Instances are drawn directly into the bounds**, onto output pixels at
the final size and angle, each layer in turn, bottom first. Layer by
layer, not instance by instance, or one instance's background would
cover art overhanging from the next. How the instances of one layer
combine depends on what the layer is, and no layer mixes the ways:

| Layer | Its instances | Done by |
| --- | --- | --- |
| Cut to Cell, paths | Cut to the cell as paths. Alpha from the union, color from the instances added up | The fill the spike picks |
| Cut to Cell, footage, stills or layers with effects | Share each pixel by the points of it each has | One Metal compute pass |
| Overhangs, made of paths | Alpha from the union, color from instances laid one over another in the table's order | The fill the spike picks |
| Overhangs, footage, stills or layers with effects | Laid one over another in the table's order, later over earlier | The same compute pass, in that order at each pixel |

Which way is taken is asked of each clip, not of the layer for good: a
layer may hold a shape and then footage. Effects that work on each pixel
alone, a grade or an opacity, don't make a picture of a path. They are
applied to the color of the fill, at the output's pixels, so graded
shapes stay as sharp as plain ones. A dissolve between two clips on a
layer mixes their two instanced pictures. A transition that moves or
cuts its clips makes a picture for each instance, and so does any effect
that can't be applied to a color alone.

"The instance drawn later wins" is about the last two, where art
overlaps its own image. On a Cut to Cell layer there is no later or
earlier.

A compute pass costs the bounds' area times how many instances reach a
pixel, not the number of instances. A fill in Core Graphics also costs
by the number of path points in all the instances together.

The pass for Cut to Cell layers was tried in Metal on an M4 Pro, for
Grid, Brick and Hexagon, scrolling, turning and changing size over 120
frames each, with one flat color on the cells, into half floats: every
pixel had an alpha of 1 and the color unchanged to the bit. Each
instance owns the points of its cell by half-open edges, so a point is
never in two or none. A pixel whose corners are all in one instance is
sampled once and the others at 64 points; those were about a tenth of
the pixels, for cells some 25 pixels wide. For one Hexagon layer it took
0.3 ms at 1080p and 0.7 at 4K for a hundred instances, and 1.7 and 3.6
for ten thousand; 16 points take about half that.

**A period picture is kept only when it is exact.** (Not built: the
direct draw is within its budget without one.) The alternative, one
period drawn once and a kernel reading it by an affine modulo, reads the
period at fractional texels wherever a stride isn't a whole number of
output pixels, which is nearly always; that is a second resampling, and
its phase changes across the picture and along a scroll, which is the
shimmer. So a period picture is made only when both strides, after the
final transform, are whole output pixels in both axes. Then the kernel's
reads land on whole texels, the picture is the same as the direct draw
to the bit, and a still pattern keeps it keyed on the pattern's render
key and that transform, fractions of a pixel included. Otherwise only
what comes before placing is kept: decoded stills at their own size, and
paths. Each frame, footage and stills are sampled from their own pixels
straight into every instance, which is their one resampling, and paths
are filled anew. A layer already drawn at the output's size is never
placed again by a fraction of a pixel.

**Too small to see.** A cell under a few pixels only shimmers. From 8
pixels down to 4 the pattern fades into the average color of its period,
and below 4 it is that color, flat. What is measured is the cell's
narrowest width in pixels of the outermost timeline, after every scale,
at full size. So the viewer at Half or Quarter and an export change over
at the same moment, and a Scale animation crosses it without a jump. The
average is got by drawing one period, by these same rules, into a
picture 64 pixels across and averaging that; an animated pattern does it
each frame, but only while its cell is under 8 pixels, and below 4 that
small picture is all that is drawn. The period is the colored one where
there are colorings. The average is of premultiplied colors with their
alpha: opaque for a pattern without gaps, and as see-through as the gaps
make it for one with them.

**Viewer quality.** At Half and Quarter the pattern is drawn afresh at
that size, by the same rules, and the viewer enlarges the picture as it
does any other. The seam rule is about the picture drawn, before the
viewer enlarges it.

**Where it sits in the compositor.** The compositor builds each frame as
one Core Image graph: every clip's picture, stack and transition is a
`CIImage`, and the app's own Metal code (blending, grading) runs inside
it as compute kernels (`CIImageProcessorKernel`, as `BlendProcessor`
is). The pattern is one more such stage. Between its input and its
output Core Image isn't asked to move or scale anything: the art's
pictures come in already at the size and angle they end up, whole pixels
to whole pixels, and the finished picture goes out in the output's own
pixels. The bounds may lie at a fraction of a pixel; the stage's output
rectangle never does: it is the whole pixels round the bounds, and the
bounds' edges are smoothed inside the stage. It asks for its inputs by
the same whole pixels, whatever tiles Core Image cuts the work into. Any
other handover would be a second resampling. That later stages leave it
where it is, but for steps in the clip's stack that move it, is a test,
not an assumption.

**Filling paths.** Shapes and text are filled today by Core Graphics
(`ShapeRendering`), which smooths every edge by itself. That is right
for a shape alone and is what makes a seam where two instances meet and
are drawn as two pictures. The union fill of [No seams](#no-seams) keeps
Core Graphics: the layer's path is repeated for every instance in the
bounds, joined, and filled once, so it is one shape with one smoothed
outline, and the shared edges inside it are no edges at all. Tried on
macOS 27.3 in a context like the app's (32-bit float, premultiplied):
two straight-edged shapes filled one after the other fall to an alpha of
0.75 along a slanted shared edge; joined, they are at 1 everywhere, as
are 60 leaning grids of 361 cells at various sizes, turns and fractions
of a pixel. The same holds for 60 grids of tiles with curved edges. It
has four conditions:

- **Every path is made simple first**, with `CGPath.normalized(using:)`,
  which gives the same area as a path without overlaps for the nonzero
  rule. It takes care of three things. A flip reverses a path's
  direction, and two overlapping paths of opposite direction cancel
  under that rule: tried plainly, the overlap had an alpha of 0;
  normalized, 1. A path meant for the even-odd rule is turned into one
  that isn't. And a stroke, which is filled as an outline already
  (`ShapeStroke.area`), may cross itself. Text and even-odd rings came
  out the same to the bit; a stroke crossing itself differed by up to 3%
  of alpha in pixels on its edge. It is done once a frame for the
  layer's path, not for each instance, and once more for its flipped
  form if the layout has flips, reversed so that both run the same way
  round: 0.004 ms for 40 points and 0.07 for a thousand, and as much
  again to cut it to the cell.
- **Edges that meet have the same points.** Where one instance's corner
  lies partway along another's edge, that edge is given a point there,
  after the cutting and normalizing. Without it the two sides are
  rounded apart, and the union shows a fault of 1 to 4 parts in 255: it
  did on Brick, on Grid with a Stagger, and on Half Turn with one. With
  it, all the layouts above, at 24 sizes and turns each, had an alpha of
  exactly 1 at every pixel. `PatternGeometry` gives the points for
  cells, and a Join gives them for the two edges it holds together.
- **It is filled in blocks.** One path of all the instances takes a time
  that grows with about the square of its points. So the picture is
  divided into blocks whose edges are whole output pixels, and in each
  only the instances that reach it are joined and filled. A block's edge
  is a pixel boundary and smooths nothing, so it can't be a seam: over
  40 pictures, 12 million pixels, the blocks gave the same alpha as one
  fill, bit for bit. Each block is a `CGContext` over its own part of
  one buffer, so they are filled on all cores at once. Blocks of 128
  pixels were the fastest or near it but for detailed instances some 14
  pixels across, where 32 or 64 was.
- **It is left out where the colors say the same.** Opaque paints that
  overhang are laid one over another, so where that comes to an opacity of
  1 the pixel is covered, and where it is 0 nothing is there. A block with
  no pixel in between takes its alpha from its colors and isn't joined,
  which art over the whole plane never needs. The other blocks are joined
  whole, not only around the pixels in between: filled over 32 pixels
  rather than 128, an edge is now and then rounded to 1 part in 255 beside.
  1,056 pictures and 22 frames of a real project came out the same to the
  bit as with every block joined, and that project's fills, 673 instances
  of ten rings, take 14 ms and not 45 at 1080p on an M2 Max (28 December
  2026).
- **It gives alpha, not color**, so the instances are filled twice. Once
  joined, for the alpha. Once each on its own, with its own
  [coloring](#alternating-colors) or gradient: added up on a Cut to Cell
  layer, where the parts never overlap, and one over another in the
  table's order where art overhangs; that picture has the thin places a
  seam is made of, so its color is divided by its own alpha, which
  leaves the color alone, and multiplied by the union's: `color =
  separate fills ÷ their alpha × union alpha`.

Adding gives each side of a shared edge its true share. Laying one over
another favors the later by up to a sixth of the difference between the
colors, in the one row of pixels on the edge, which is accepted where
art overhangs. What is added is filled at half its opacity, since Core
Graphics stops at 1 and two halves of an edge can come to a little more;
the division takes the half out again.

Where the union's alpha is 0 the result is nothing, and there is no
division. Tried on the leaning grids with three colors: alpha 1
everywhere, where the separate fills alone went down to 0.68; a single
flat color came back to within a ten-millionth; and no color fell
outside the ones used, whether laid over or added, filled in blocks, on
Grid and Brick. The union was above 0 at no pixel where the separate
fills were empty. Gradients weren't tried. The cost is the same two
fills however many colorings there are. An opacity below 1 on the whole
art is applied after; art whose parts have different opacities is filled
a part at a time.

Times for the union's alpha on an M4 Pro, in a release build, in
milliseconds, for tiles with wavy edges:

| Frame | Instances | Points each | As one path | In blocks, one core | In blocks, all cores |
| --- | --- | --- | --- | --- | --- |
| 1080p | 104 | 200 | 5.2 | 4.0 | 0.8 |
| 1080p | 1,008 | 40 | 30 | 7.2 | 1.2 |
| 1080p | 1,008 | 200 | 215 | 20 | 3.1 |
| 1080p | 9,975 | 200 | 22,700 | 187 | 26 |
| 4K | 1,008 | 200 | 180 | 26 | 4.2 |
| 4K | 9,975 | 200 | 18,200 | 183 | 25 |

The separate fills for color, on one core and not in blocks, took 11 ms
for the third row and 86 for the fourth; they divide into the same
blocks. Ten thousand instances in a 1080p frame are 14 pixels across,
near where the pattern [fades to a flat color](#drawing-it). The fills
cover the bounds, and the room round them where an effect reads that
far. Both are handed to the GPU without a copy, as shared memory the
contexts draw into and Metal reads as textures. Reading the two and
combining them into one half-float picture took 0.6 ms of the GPU's time
at 1080p and 2.1 at 4K, 0.8 and 2.6 in all. The spike does it on a
slower Mac and inside the compositor.

If the spike finds the union fill fails the seam tests there, or is too
slow, a Metal fill with hard shared edges and several samples a pixel is
written instead: outlines, strokes, holes and gradients, first for flat
fills; the app has compute pipelines but no render pipeline yet, so that
is a renderer to write. Art that doesn't meet itself keeps the Core
Graphics picture, whose smoothed edges lie over other art or are meant
to show.

**Color.** Pictures are in the pattern timeline's own encoded values
(Rec. 709, PQ or HLG), without color management, in half floats with
alpha premultiplied; coverage and blending are in float. Footage and
stills are converted into them first, as in any timeline.

**Grading a pattern clip comes after its bounds are filled**, with the
rest of its stack, so it grades the finished pattern once. Grading on
the art inside comes before, and shows in every instance.

### Effects inside a pattern

A layer's effects run in the order of its stack, as everywhere; a grade
below a blur grades what was blurred. What a pattern adds is where in
that order the layer is instanced: just before **the first effect that
reads more than its own pixel's art**: one that reads around it (blur,
glow, sharpen, a distortion), or a Blending step, which reads what is
below. With neither, it is instanced after the whole stack.

- **Before that point** the effects work on the art once, and every
  instance has the result. A gradient or a vignette is in the layer's
  own space, as its Transform is, so each instance has its own.
- **From that point on** they work on the layer's **instanced** picture,
  so what is read across a cell edge is the neighbor as it really is: on
  Grid a slide of the same picture, on Pinwheel a turn of it, which the
  layer's own canvas can't supply. A gradient or a vignette here is
  still each instance's own, worked out at each pixel from its place in
  the instance that has it, or that was drawn there last where art
  overhangs.
- **That picture is on the output's own pixels**, and covers the bounds
  with room around them for what the effects read, filled with the
  instances that lie there. It isn't one period made to wrap: a stride
  is seldom a whole number of pixels, so reading a wrapped period would
  be a second resampling. Its cost is a picture the size of the bounds
  for each layer that needs one, which `FrameMemory` counts. The room
  adds up over effects that follow one another and is limited to the
  canvas margin; a frame that takes too much memory is drawn smaller in
  the viewer and refused by an export, as now.
- **Blending** reads the instanced picture of the layers below, as
  finished as they are at that pixel, so art overhanging a neighbor
  blends with the neighbor's background.
- **A Transform from that point on** has no meaning for one instance,
  since the picture holds them all, and moving it would take the layer
  off the lattice. Its Position, Scale and Rotation are dimmed with a
  note and do nothing, as steps that can't work are on a clip set to
  [Pass Through](effects.md#pass-through); its Opacity works.
- **Masks** on the art don't move the line, feathered or not: a mask is
  worked out from its own shape and not from the pixels around. After
  the line it is, as a gradient is, each instance's own.
- **Adjustment clips** adjust the instanced result of the layers below
  them, in such a picture. A mask on one is art like any other and is
  instanced with it. An adjustment over the pattern clip adjusts the
  finished picture.
- **Layer masks inside a pattern** cut with the mask layer's instanced
  picture, by the same mixing as anywhere. A mask layer set to Overhangs
  therefore masks across the cell's edge, and one Cut to Cell stops
  there.
- **An effect with a direction**, a motion blur say, has that one
  direction over the instanced picture, so on a layout with turns or
  flips the pattern still repeats by its strides but the instances no
  longer match when turned. The effects panel notes it.

The effects panel draws a line where the layer is instanced. It is there
to read, not a barrier: dragging an effect past it reorders the stack as
always, and the line moves to suit.

## The model

- `Timeline.pattern: PatternSetup?` makes a timeline a pattern: the
  layout, and the cell's, its Center's and the Offset's controls
  keyframed in the timeline's time. A layer's volume is keyframed so
  today (`AnimatedParameter.layerVolume`), so the lanes and graph editor
  have a way to reach it. Joins aren't here but on the control they
  hold ([what step 11 built](#what-step-11-built)). Its
  keyframes have to be counted wherever a clip's are: the render key,
  the ranges in which the picture changes, and `alignToFrames`.
- A pattern clip keeps the source it would have, `.timeline(id)`. Some
  70 files read a clip's source, for loops, uses, saving, sound and
  more. Each is checked rather than assumed, and these first: duration
  for clips with no end, filmstrips, sound extraction, render keys,
  nesting limits, Find All and the question before a delete, paste
  between projects, and locating missing files.
- `TimelineClip.patternPlacement`: Size, absent while it follows the
  frame, and Contents, keyframed in the clip's time as its anchor point
  is. The fit isn't saved: it is worked out from the two frames, as for
  a nested timeline.
- `TimelineClip.afterItsEnd`, apart from it, since clips of animated
  pictures have it too and have no Size or Contents. Other clips can't
  have it: scripts and loading refuse it there.
- `TimelineLayer.cellReach`: `.cutToCell` or `.overhangs`, used only in
  a pattern.
- `TimelineLayer.mask`, for any timeline.
- `Timeline.guides`, for any timeline.
- `PatternGeometry` (`Model/Patterns/`): the table of symmetries, the
  cells each layout allows, a tile's outline, Joins, which instance a
  point belongs to, the instances touching a rectangle, and the
  instance-to-coloring map. No UI, no drawing.
- In the file these are optional fields, left out at their defaults, and
  `formatVersion` stays as it is. Loading is strict
  ([effects.md](effects.md#loading-is-strict)): a field it doesn't know
  is refused by name. So an older version of the app refuses a project
  with masks, patterns or guides rather than dropping them, even for one
  guide, and still opens one without. What the person reads there is
  that version's own message, which gives the unknown key and its place,
  so it can't be made friendlier from here; the release notes say which
  features need the new version.

A script sees a pattern as a timeline with those settings, under
`timeline.pattern`.

## Alternating colors

Status: **built**, but not yet tried in the running app.

Instances take turns between two or three **colorings**, so interlocking
tiles stand apart, as Escher's light and dark birds do. The art is drawn
once, and a rule decides which coloring each instance has.

**What a coloring is.** Something done to a whole instance's colors as it
is sampled, and not other layers shown or fills swapped, so the art is
still made once and footage is colored as shapes are. The first coloring
is the art as it is drawn. The second and third each have a **Tint** and
how much of it (**Tint By**), a **Hue** turned by degrees, a
**Saturation** and a **Brightness**. A Tint is what white becomes; black
stays black. Switched off it does nothing, and its opacity counts. New
ones are only darker (65% and 35%), so that turning Alternate on shows.
`ColorChange` folds the four into one 3 × 3 matrix with nothing added,
which therefore works on colors multiplied by their alpha, on a
gradient's stops and on footage alike. Grades of the art come before it.

**Palettes** (`PatternPalette`) set both others at once, picked from
pictures of the pattern's own art in each, as a layout is. There are
twelve. Some change the art's colors (Shades, Near Hues, Opposites, Triad)
and so do little to gray art; others tint it (Sunset, Ocean, Forest). A
pattern without colorings gets as many as its layout needs to keep
neighbors apart. One takes the place of what was set, keyframes too. It
isn't remembered: the field names the palette whose settings are there,
or says Custom. Two colorings use a palette's first color, and going over
to three adds its second.

**The rule** is found, not picked. `ColoringMap(_:on:)` looks through the
rules where each stride and each move of the layout goes on by a fixed
number of colorings, so every one of them repeats, and takes the one with
the fewest neighbors alike along an edge; then one that has every coloring
somewhere, that the turns and flips keep, and that shares the instances
out evenly. A corner touching doesn't count. So Grid's two are a
checkerboard.

- **Three keep every neighbor different on every layout.** Two can't
  where three cells meet that are each beside both others: Brick, Half
  Drop, a leaning or staggered Grid or Half Turn, Hexagon, Hexagon Half
  Turn, Three Turn, and Three Turn and Mirror. The inspector says so
  there, and that three can.
- **Two follow the whole symmetry** but on Three Turn and Three Turn and
  Mirror. A flip or a half turn between neighbors can only swap two, so
  three are kept by the slides and not by those.
- It is worked out once for a layout and kept. A Stagger or a Lean that is
  animated doesn't make instances change colors, except that three change
  where the Stagger passes zero, since the neighbors do.

**Animated**, each number and the Tint have keyframes as the Offset has,
so a coloring can become the art's own and back. How many there are, and
which instance has which, isn't animated.

**Where it is set**: in the pattern (Colors, in the inspector), so
everywhere it is placed has the same. For another set of colors,
duplicate the pattern.

**A layer can be left out**: *Same Colors in Every Instance*, with a clip
on it selected (`TimelineLayer.keepsColors`).

**Strides.** What is meant to leave the pattern as it was goes by the
colors too. Contents in strides count in each stride as many times over
as brings the colorings round (`ColoringMap.rounds`), so a scroll of whole
ones still loops exactly. The number is kept when colorings are added or
taken away, not the place: a scroll that looped goes on looping, but goes
farther in the same time, and a clip whose Position isn't zero shifts. In
pixels neither happens. The handles catch only on places where the colors
agree (`isKept`), a one-click scroll runs until they do, and the average
of a pattern too small to see is of all of them
(`PatternGeometry.strides(keeping:)`). A one-click
scroll [goes on looping](#three-places-to-animate) as colorings come and go.

**Overhanging art** keeps its home instance's coloring where it reaches
into a neighbor, which the drawing order gives for nothing. Where it lies
over an instance of another coloring, the designer hatches the overlap
closer and says so, since that shows whatever the art is
(`PatternFaults.mixedOverlaps`).

**Effects** that read around a pixel read the neighbors as they are
colored. One after those with a place in the frame is drawn for one
instance and [given to all](#effects-inside-a-pattern), so with colorings
it is drawn once for each. With three, on layouts with flips or half
turns, two instances of one coloring can have neighbors of different
ones; such a picture then has the home instance's arrangement of them, so
a blur's edge may take a little of the wrong neighbor's color.

**Saved** as controls of the cell and a field of the layer, left out of
the file until they are used.

Not built: colors swapped for chosen ones, a lookup, the turn order
moving over time, four colorings or more, and other colors for one placed
clip. Instances playing at different times or turned by different amounts
is [not in this plan](#not-in-this-plan): it would mean a picture an
instance.

## Issues expected

**The designer**

- `KeyframeDesignSession` holds one clip's effects; this needs a session
  holding a timeline. It is simpler for changing nothing else.
- The window's mode: the editor's timeline gives way to the card, four
  panels stay live and retarget to the pattern, and the surface goes
  back to the same timeline, playhead and selection after. `DraftCard`
  and `liveFrame` aren't the shape of that; a `WindowMode` is, with the
  card as one part.
- `ProjectState.lock` locks clips; it must learn to lock a timeline,
  and the lock must be honored by deletion (`RemovalRequest`), rate
  changes and media deletion in every window, since the browser is
  live.
- `KeyframeGraphHUDs` holds one designer at a time. The Pattern Designer
  isn't one of them, so a designer of the art's opens over it as a card
  whose Done is one step of the pattern's (`ProjectHistory.hostsDesigners`),
  which is how a new shape or text is made in a pattern. From the menus the
  Mask and Keyframe Designers are still disabled here with the reason; the card has a graph editor
  inside it for the pattern's own keyframes, as the Keyframe Designer's
  has (`KeyframeGraphStack`); masks are still drawn with the viewer's
  tools and set in the effects panel, and the effects panel adds and
  moves keyframes on the art as it does anywhere, so the art can be
  animated without the Keyframe Designer. A pattern inside a pattern is
  edited by finishing this one first.
- Deleting a pattern in use asks first, saying which uses go with it, as
  for a timeline (`RemovalRequest`). Renaming one needs no question,
  since uses are by ID. Changing its frame rate moves the art onto the
  new frames, as a timeline's does (`alignToFrames`), and is a step in
  the designer; a clip's Contents keyframes are in the clip's time and
  don't move, which the note on the step says. A pattern placed in
  itself, at any depth, is refused as a timeline loop is.
- A 24p pattern on a 30p timeline falls between host frames at its loop
  point. Nothing converts rates: a nested timeline is resolved at the
  parent's frame times, so the loop has to be taken in exact time, not
  in frames counted at either rate.
- It opens on what is named at the click, and is tested from its menu
  item in a project set after the window shows, as `AGENTS.md` says.

**Art**

- Dragging rounds Position to whole pixels, which would leave gaps of up
  to half a pixel beside a hexagon. A snapped value keeps its fraction,
  and so does a typed one.
- A mask ends a shape's vector outline, so a masked Solid would snap and
  shape the tile as its whole rectangle. Hard-edged path, box and
  ellipse masks are cut from the outline as paths; feathered masks,
  keys, footage and stills use the edge of their alpha, found once the
  drag begins. For footage that is per frame, and its cost has to be
  measured.
- Turning a clip off silences its linked sound. Hide Originals therefore
  detaches the sound first and hides only the picture. Copies come in
  without sound; sound put in a pattern plays once, not once an
  instance.
- A Join on a point that a later edit deletes has to be released and
  said.

**On the timeline**

- After Its End means a clip with no end, or one that starts again.
  Trimming, filmstrips, transitions, nested time and the composition's
  tracks each assume an end. Animated pictures need the same, so it is
  one step, and a step of its own.
- A loop is only smooth if the pattern ends as it began. Show Last
  Frame shows the join, and doesn't fix it.
- Two Scales (Contents' and the clip's Transform) and two Positions are
  easy to mix up, and the Offset makes a third inside. The viewer's
  handles move the clip; Contents has a dashed one of its own, shown
  while its group is picked; the Offset's is only in the designer.
- A pattern placed in a timeline with a different color space isn't
  converted, as no nested timeline is today
  ([rendering.md](rendering.md)). Nothing says so now; placing such a
  pattern should warn, and so should changing the color space of a
  pattern already placed. Converting is outside this plan.

**Drawing**

- A very large bounds with tiny cells is many samples; `FrameMemory` and
  `fitsTexture` must count the instanced pictures that effects inside a
  pattern take, with the room around them, and the frame-time budget is
  what limits the rest.
- Instances out of the bounds are skipped; those touching it are found
  by `PatternGeometry` from the bounds' rectangle in lattice
  coordinates.
- Patterns in patterns multiply. They count toward `NestingLimit`.
- Alpha of exactly the format's maximum is at the mercy of each GPU's
  fill rules, so the seam tests run on every GPU family the app
  supports, which CI doesn't have: a named manual gate before each
  release, on a list of machines kept with the tests.
- The union fill joins a path repeated once an instance, block by block,
  and fills it twice; a path of a thousand points in a hundred instances
  is a hundred thousand points for Core Graphics each frame. At those
  sizes it is within the [times measured](#drawing-it) on an M4 Pro; the
  slowest Mac is the question.

## Accessibility

By [accessibility.md](accessibility.md): the cell is an element that
says its layout and size, with actions for each handle, and the arrows
move and size it by a pixel. What a drag caught on is announced, and
whether it made a Join. Gaps and overlaps are hatched differently as
well as colored, and Check says how many there are and where. A masked
layer's header says what masks it, and a mask's what it masks and that
its sound plays. Guides are elements with a position.

## Testing

- **Seams**, first and always run: opaque art gives alpha of the
  format's maximum at every pixel, over a color that would show, for
  each layout, at many sizes, turns and fractional offsets and along a
  slow scroll; at Full, Half and Quarter; with cut layers, overhanging
  art and art that meets itself edge to edge through a Join, as shapes,
  stills and video; at cell corners where three and four cells meet in
  one pixel; with a blur on a cut layer on Grid and on Pinwheel; through
  a pattern clip inside a nested timeline that is itself scaled and
  turned. A Solid exactly the size of its cell, on a Cut to Cell layer,
  in every layout, as the plainest case; staggers of every kind, whose
  corners meet edges; a gradient across a Join; a nested timeline drawn
  at its own frame and resampled. One flat color stays that color, in
  the timeline's encoding and once rounded to it; so do two colorings on
  either side of an edge. The picture is unmoved by the stages after it.
  The direct draw and the period picture, were there one, agree to the
  bit. The frame-time budget is a number the tests enforce, for one
  cut layer and one overhanging layer of paths, 1,000 instances of 200
  points: 8 ms at 1080p and 12 ms at 4K on an M4 Pro, about half a frame
  at 60 frames a second, which the [times measured](#drawing-it) leave
  room for. The number for the slowest machine the app supports is set
  by the spike, by running it there. CI has neither that machine nor
  every GPU, so both the timing and the seams are run by hand on a list
  of machines kept with the tests, before each release.
- **Geometry**: for all 17 symmetries, points tried at random, and
  points made to lie on edges and corners, belong to exactly one
  instance; every cell the handles allow leaves no gap; a tile has its
  cell's area while no art overlaps; art across a glide axis is allowed
  and across a mirror line refused; a Joined edge and its image are one
  line to the bit after a turn of 60° and a flip; the
  instance-to-coloring map follows each colored group's rule.
- **Order**: a background never covers a neighbor's overhanging art;
  where art overlaps its own image the later instance wins, the same in
  Art with Neighbors and in the finished pattern.
- **Three levels**: some art moved, Offset moved, Contents moved and the
  clip moved, each alone and together, land where worked out by hand;
  Contents never bares an edge; one whole stride, of the colored pattern
  where there is one, looks the same; Size keyframes don't slide the
  home instance; a clip at twice the speed loops twice as often and
  moves its Contents no faster.
- **Fit**: one pattern in a 1080p, a 4K and a square timeline shows its
  cells at the same part of the frame's fitting side, with no bars;
  Actual Size gives the pattern's own pixels; changing a timeline's
  frame refits it; blurs inside keep their look; edges at 4K are as
  sharp as a pattern made at 4K.
- **Joins and Follow Art**: a keyframed point with a Join stays on a
  mirror line that moves; IDs outlast adding and removing points; Follow
  Art gives each frame its own cell, leaves joined art out, and isn't
  offered when nothing else is left; two Joins on a point, a third
  refused, Joins after a split, a duplicate and a paste; a smaller cell
  loses no art.
- **Small cells**: a Scale animation through 8 and 4 pixels has no jump,
  and Full, Half, Quarter and an export change over at the same moment.
- **Effects inside**: on Grid and on Pinwheel against golden images,
  with a grade above a blur and below it, which differ; a gradient is
  per instance; a blur reads a turned neighbor; Blending on art over a
  neighbor's background; a Transform below a blur does nothing and says
  so.
- **Layer masks**: each mode; a mask that covers everything changes
  nothing, with each blend mode, an adjustment and a two-picture
  transition on the masked layer; Layer Above after a reorder, with a
  layer added in between and over an audio layer, and by ID after a
  reorder; a blending mask layer, the same with Also Show on and off; a
  mask moved, trimmed, with effects, masked itself; a transition between
  the masked layer's own clips, against a golden image; a gap; circles
  refused in the interface and on loading, with the layer named; the
  mask layer hidden; one mask on several layers drawn once; renders and
  exports the same as the viewer.
- **Snapping**: features and targets with known answers, at several
  zooms; a turned box's edges; lines at 60°; the dragged art's own
  images under a turn and a mirror; none offered for a slide of the
  whole, or for a feature to its own glide; an edge resized to the slid
  image of the opposite one; ties; guides; one state for viewer and
  timeline; off with N and Command; a drag begun with Command held, by
  the arrow and by the pen, snaps until it is pressed again;
  Command-click still adds to a selection. A press of Command during a
  drag is a change of modifiers and not a mouse event, and is sent as
  one.
- **Handles and keys**: each row of the table, by real events; arrows
  nudge by a pixel with snapping on.
- **Session**: after Cancel the project equals what it was, imports
  aside; Done is one step, and no other timeline differs; edits made
  elsewhere meanwhile stay; the lock refuses an edit, a deletion and a
  rate change from another window; an import meanwhile isn't undone by
  ⌘Z in the session and is a step before the pattern's after it; New
  Pattern from Clips, open, Cancel, ⌘Z leaves the project as it was, and
  the copies' times and transforms are as said.
- **Import**: a GIF with uneven delays, one frame, transparency, and
  each disposal; an APNG by extension; a PDF exported at 4K stays
  sharp. `FrameIdentityTests` for video inside a pattern, looped and
  retimed, and for an uneven-frame movie or provider.
- **Project**: save and load with every new field; an older version
  refuses the file and says why; paste between projects brings media and
  nested patterns, and a pattern changed since keeps the project's
  version, with the note, while an unchanged one says nothing; Paste as
  New Pattern; drags between projects refused.
- **Real events** and **snapshots** of the card, the mode, and its menu
  item.

## Building it

Each step leaves the app working, and the first five are useful alone.

1. (Done; the spike's answers are [below](#what-the-spike-found).)
   **Solid**, and beside it a throwaway **spike** of the drawing, its
   cells written in by hand: Grid, Brick, whose corners join three
   cells, a hexagon, and one layout with a flip, with one cut and one
   overhanging layer, scrolling, and a flat shape meeting itself through
   a Join, run against the seam tests at fractional strides. It answers,
   with numbers: whether the union fill passes with gradients and inside
   the compositor, and is fast enough on the slowest Mac the app
   supports; what both passes cost inside the compositor, with footage
   in the cells, at 1080p and 4K, with a hundred instances and with ten
   thousand, which sets the frame-time budget there; and whether 16
   samples at a boundary look as good as 64. It has two colorings, a
   gradient, a stroke, text, and a flipped instance overlapping one that
   isn't, from the start. Nothing of the model is shaped until these are
   known.
2. (Done.) **Layer masks** ([layer-masks.md](layer-masks.md)).
3. **Formats** (done): animated pictures as videos, through a movie,
   `.apng`, PDF and `.ai` pages.
4. **After Its End** (done): clips with no end,
   through trims, filmstrips and transitions; Reimport as Video. A
   pattern's, in nested time with its sound, came with pattern clips
   (step 8), on the same `SourceFold`.
5. (Done.) **Snapping in the viewer**, with guides, the magnet, N and Command.
6. (Done, in `Model/Patterns/`.) **The geometry**, in the model alone,
   with its tests: symmetries, cells, Joins, the coloring map. What a Join
   names in the file, and IDs for path points, come with step 11, which
   makes them.
7. (Done, in `Rendering/Patterns/`; [measured](#what-step-7-measured).)
   **Drawing without seams**: the chosen fill, Cut to Cell and
   Overhangs, then Grid, Brick, Half Drop and Hexagon, with its tests,
   before any interface. It goes no further until they pass, on these
   layouts, within the frame-time budget.
8. (Done; [what was built](#what-step-8-built).) **Pattern clips**: patterns in the browser and on the timeline, Size,
   Contents and After Its End, saving, exporting, paste between
   projects. New Pattern makes one, which opens as any timeline does,
   with its layout, cell and Offset in the inspector, so patterns can be
   made and edited before there is a designer. What ships here has those
   four layouts only.
9. (Done: [what it built](#what-step-9-built).) **The other layouts**,
   each with the seam tests of step 7, tiles, and effects inside a
   pattern with theirs.
10. (Done: [what it built](#what-step-10-built).) **The designer**: the
    window mode, session, lock, live panels, the views, New Pattern and
    New Pattern from Clips.
11. (Done: [what it built](#what-step-11-built).) **In the designer**:
    cell handles, snapping to neighboring instances, mirror lines and turning points with Joins, Fit Cell to
    Art and Follow Art, then Check.
12. (Done.) **Alternating colors**, [as described](#alternating-colors).

### What the spike found

Run on 22 December 2026 on an M4 Pro (macOS 27.3), as a program of its
own with a `CIContext` set up as the compositor's, drawing by a
`CIImageProcessorKernel` into half floats. Then thrown away.

- **The union fill is used.** For Grid, Brick, Hexagon and Mirror, at 24
  sizes and random turns and offsets each, squeezed ones included, every
  pixel had an alpha of exactly 1: flat and gradient fills, in three
  colorings, added up and laid over, and with a stroke and text over the
  cell, flipped instances overlapping ones that aren't.
- **Areas are normalized one by one and joined as they are**, never
  united with one another first. Uniting art with its cell gives the
  cell's edge points where the art crosses it, which the neighbor's side
  of that edge doesn't have, and the edge showed: an alpha of 0.98. The
  same goes for a path cut to its cell: a point it gets on an edge has to
  be given to the edge it meets.
- **Its pictures are kept for the next frame.** New memory each frame
  cost more than the filling: 4.9 ms in place of 2.8 for 179 instances at
  1080p. Alpha is one float a pixel and color four half floats.
- **64 samples at a boundary, not 16.** Against 1,024 of them on busy
  footage, 16 were off by up to 13.7 parts in 255 (2.9 on average) and
  64 by up to 3.9 (0.6).
- **Times** in the graph, reading back included, in milliseconds. The
  paths have 200 points, filled for alpha and for color; footage is
  1080p, in Hexagon's cells:

  | Frame | Instances | Paths | Footage, 16 | Footage, 64 |
  | --- | --- | --- | --- | --- |
  | 1080p | 179 | 2.8 | 1.5 | 2.9 |
  | 1080p | 1,546 | 7.9 | 3.5 | 6.2 |
  | 1080p | 14,716 | 60 | 9.1 | 29 |
  | 4K | 178 | 5.7 | 3.4 | 5.2 |
  | 4K | 1,541 | 10.7 | 5.8 | 11.2 |
  | 4K | 14,667 | 61 | 14.0 | 41 |

- **Not answered:** the slowest Mac the app supports. There was none to
  run it on, so the frame-time budget is the M4 Pro's alone.

### What step 7 measured

`PatternSeamTests` run with the suite. They passed on 22 December 2026 on
an M4 Pro with macOS 27.3, the only Mac there was; before a release they
are to be run on each GPU family the app supports, and this list added to:

| Mac | macOS | Seams | Budget |
| --- | --- | --- | --- |
| M4 Pro | 27.3 | Pass | 5.7 of 8 ms at 1080p, 9.5 of 12 at 4K |

`PatternBudget` (release build, by hand) has the frame-time budget, and
gave these times for a whole frame, one layer cut and one overhanging,
each of paths of 200 points, or with 1080p footage as the cut one, in
milliseconds:

| Frame | Instances | Paths | Footage |
| --- | --- | --- | --- |
| 1080p | 100 | 2.5 | 6.5 |
| 1080p | 1,000 | 5.5 | 14.7 |
| 1080p | 10,000 | 43 | 61 |
| 4K | 100 | 7.0 | 14.1 |
| 4K | 1,000 | 9.6 | 26 |
| 4K | 10,000 | 41 | 86 |

With three colorings (23 December 2026), 1,000 instances take 14.1 ms of
paths and 20.6 of footage at 1080p, and 24.3 and 34.9 at 4K:
paths then need a color pass, as with a gradient. The budget is for one.

Found on the way:

- **Core Image takes two stages with the same inputs for one**, however
  their arguments differ, and draws the first in both places. Each stage
  has a last input of its own, a pixel of a color no other has.
- **A point one paint gets on an edge goes to the others on that edge**
  too, in the same instance as well as its neighbors: a circle crossing
  the edge of its cell gave the background under it an alpha of 0.988
  there.
- **A see-through gradient takes the place of the instances before it**
  by its coverage, rather than being laid over them, which made it
  thicker along the edges they share.
- **Art drawn as a picture first goes on past the cell's edge** where it
  ends there, by two and a half output pixels where it overhangs: that is
  as far as its smaller sizes are read.
- A layer that is one flat color is filled once, for its alpha alone.
- What a pattern adds to the drawing is kept in functions of its own and
  its values to one side (`Boxed`): room for them in `finishedPicture`'s
  part of the stack put the deepest nesting past the end of it.

The **period picture** isn't made: every frame is drawn directly. It is
a saving and not a difference in the picture, and the direct draw is
within its budget without it.

### What step 8 built

- **New Pattern** is in the Design menu, the browser's Generators tab and
  the timeline's New Shape popover. It makes `Pattern 1` with the main
  timeline's settings and opens it: an empty layer over an empty
  Background layer that is Cut to Cell, which the first shape and the
  first Solid go onto (`emptyLayer`), later ones making layers of their
  own.
- **Its settings** are in the inspector while it is open with nothing
  selected (`PatternInspectorGroups`): Layout, with Brick and Half Drop
  as names for a Grid's Stagger, the cell and the Offset, keyframed on
  the pattern's own ruler. Each layer says whether it stops at the
  cell's edge there and in its header's menu.
- **The Pattern group is saved as an effect** (`.patternClip`), so its
  keyframes, lanes, graph and copying are those every effect has, and
  the cell's as one too (`.patternCell`, in `PatternSetup.cell`). It is
  always first, can't be removed, moved, duplicated or put on another
  clip (`keepPatternGroup`), and isn't copied with a clip's effects or
  saved in a preset. A clip playing only a pattern's sound has none.
- **Every round of a looping pattern is a nested timeline of its own**
  while flattened (`PatternFlattening`). The first counts toward the
  limit of 20,000 clips in nested timelines, and later ones toward one of
  their own, 100,000 (`NestingLimit`, [rendering.md](rendering.md)),
  since they add up only with the clip's length. `LOAD_LIMITS=loops`
  measured, in a debug build, a one-second pattern of 13 clips:

  | Rounds | Length | Building | Peak memory |
  | --- | --- | --- | --- |
  | 360 | 6 min | 0.6 s | 74 MB |
  | 1,440 | 24 min | 2.4 s | 196 MB |
  | 5,760 | 96 min | 9.7 s | 635 MB |

- Contents' keyframes are kept in the clip's source time, as every
  effect's are. At a steady speed they stay where they were on the
  timeline when it is changed; where Speed is itself keyframed they can
  drift from it.
- **Scripts** read and set a pattern as `timeline.pattern`, make one
  with `project.add_pattern()` and place one with `timeline.place()`
  ([python-scripting.md](python-scripting.md)).

### What step 9 built

- **All 19 layouts are in the Layout menu**, each with its small picture
  (`PatternLayoutPicture`): a lopsided hook in its cells, the mirror
  lines and the turning points. The drawing needed no change for them:
  `PatternSeamTests` passed on each as it was, and
  `everyInstanceLiesAsItsMoveSays` checks that art lies in every instance
  as the layout's own move for it says.
- **Effects inside a pattern** (`PatternLayers`, `PatternInstancing`)
  work as [designed](#effects-inside-a-pattern): the effects panel and
  the compositor go by one rule for where a layer is instanced, and a
  test compares them. A blur, a glow or an adjustment inside a pattern
  gives, on every layout, the same picture as the effect on the finished
  one, to 0.004.
- **An effect with a place in the frame** below the line, such as a
  vignette or a mask, is drawn once, around the home instance among its
  real neighbors, and that picture shared out to every instance. Its
  package says so by using a point or the frame's size in its numbers
  (`isPlacedInFrame`). Where art overhangs, a pixel is the last drawn
  instance's that has art there, and what none has goes by the cells.
- **Room** is what Core Image says each effect reads, added up and
  limited to the canvas margin. A pattern turned or squeezed in its frame
  with such an effect in it is drawn upright first and then resampled
  once, so that a blur is as wide in the pattern's own pixels each way.
- **Effects that read other moments** (Feedback, Slit-Scan, Flow Smear)
  work on each instance's own art, so the line comes after the last of
  them, whatever is above it.
- **Wipes and transitions drawn from two pictures** at the ends of a clip
  that has effects below the line are drawn as before: each instance's
  own picture, effects and all, then repeated.

Tiles are worked out and tested on every layout (`PatternGeometry.tile`,
`overlaps`); the outline is first shown by the designer (step 11).

### What step 10 built

- **The mode** (`WindowMode`, `PatternDesignController`). The card is one
  of the window's own panels rather than drawn over it: a strip
  (`PatternDesignerBar`) above the editor's timeline, which shows the
  pattern, with the settings (`PatternDesignerSettings`) beside it. Its
  `DraftCard` is `isInPlace`: it takes undo and Close and is asked before
  quitting, but blocks nothing. The header rests, and with it Export, the
  timeline menu and the console; New Pattern rests too, and opening
  another timeline is refused with a note. The viewer's own transport
  goes on working, since it plays the pattern. In a window too narrow for
  the settings beside the timeline they are in the inspector alone, while
  nothing is selected; Duration is in the strip as well
  (`PatternDurationField`), so it always shows. The audio meter and Scrub
  Audio are offered only while footage in the pattern has sound
  (`offersSound`).
- **Other designers** (Motion, Keyframe, Mask, Beat Match) don't open
  while a pattern is being designed, nor it while one of them is open in
  the project: the history holds one session at a time. Graph windows
  open, and undo the designer's steps.
- **The lock** (`ProjectState.TimelineLock`). Each window writes the
  project through a binding that says which window it is
  (`ProjectState[from:]`). Only the designer's may change the pattern; no
  window may delete it, or delete or replace with another take the media
  and timelines it uses, or that a step of the session may put back. A
  file found again elsewhere is the same media.
- **The views** are of a project made for the viewer alone
  (`viewingPattern`): the pattern's timeline holds one clip of a copy of
  it. Art with Neighbors leaves the Offset out, so handles on the art are
  on the art; Pattern has no handles. The dimming
  (`PatternNeighbors`) draws the layers again in white and black for whose
  they are, and multiplies: the neighbors are at 35%. It goes by the art
  and its order, not by blends, or by how far a glow or blur spreads.
- **New Pattern from Clips** has Keep Originals and Hide Originals. A
  transition from a clip left behind is dropped, as is a mask or an
  adjustment's reach on one.

### What step 11 built

- **One measure of the art** (`Drawing.artOutlines`), made by the
  compositor's own drawing, for Fit Cell to Art, Follow Art, the tile's
  outline and Check, so that they agree with each other and with the
  picture. Shapes, text and opaque stills and footage give their paths,
  after their moves and hard masks; anything else is drawn, no more than
  1,536 pixels on its longer side, and traced where alpha is a half
  (`AlphaOutline`). Art is looked for as far as a frame's width past the
  frame. Motion blur is left out. Off the render path `PatternMeasuring`
  draws a frame small to be given the footage's frames for it.
- **Fit Cell to Art** (`PatternFit`), on the strip and once on a pattern
  made from clips, where every layer counts, since nothing of the clips
  is to be lost. A fit is the least scale at which every side of the
  layout's cell has the art and the Spacing within it; a hexagon's
  proportion is searched for the least area. Stagger, Lean and Point
  stay as set.
- **Follow Art** and **Spacing** are controls of the cell, saved and
  scripted as the others are, neither keyframed. Follow Art hides the
  size's rows. The compositor sizes the cell as it draws each frame, so
  playback and exports measure drawn art once more each frame. During a
  drag in the designer the cell keeps the size it had.
- **Handles** (`CellHandles`, `PatternMoveHandles`): the cell's corners
  and sides, a diamond each for Stagger and Lean, and its inside, which
  moves the Center. A hexagon's slanted sides have none: its tips change
  the Height. Lean's is on the left side and Stagger's on the edge it
  slides, both clear of the middle. Pattern has the Offset's, over the
  finished picture, and no other tool. Contents' show while the clip's
  Pattern group is picked in the effects panel, dashed. The Offset's and
  Contents' don't snap.
- **Handles that move together** (`PatternHandles`, added later):
  `handleImages` says which handle each is the image of, by a link or by
  a whole stretch, and everything reads that. Drawing goes from source to
  image (`joining`); an edit of an image goes back to its source first
  (`carrying`). The link is an optional `handles` in a Join's entry.
- **The tile** (`PatternGauge`, `PatternOverlay`) is outlined over the
  art while handles show, found again in the background when a drag
  ends or the playhead stops.
- **Check** (`PatternMeasure.faults`, `PatternChecker`) hatches gaps in
  red lines and overlaps in crossed yellow ones, says how many frames
  have each and goes to the next at each press. A gap is an opening
  narrower than 4% of the cell; a wider one is taken as meant, or every
  pattern of dots would be nothing but gaps. A soft edge is told from a
  gap where only its layer covers that part, and the layer is named.
- **Snapping in the designer** (`PatternSnapTargets`): the art of the
  neighboring instances, by its corners and straight sides or, for a
  detailed or curved outline, its box; the layout's mirror lines and
  turning points; and the cell. The dragged art's own images are given as
  moves (`SnapImage`). The cell's handles catch on the art where it is.
- **Joins** (`PatternJoin`, `PatternHold`) are kept on the control they
  hold, not in a list on the pattern: a path's control has them for its
  points, and a Position (a Transform's or a shape's) for a whole piece.
  So moving, trimming, splitting, undo and a drag being held carry them
  without anything to keep in step. Each names an instance of the layout,
  not numbers. They are made when a drag, or the pen, comes to rest on
  what it caught on, and are worked out as the clip is drawn
  (`[Effect].joined`), after its keyframes and the rest of its stack,
  whole pieces first. In the file they are `points` and `joins` on a Path
  control and `holds` on a Position, absent without any. A path whose
  keyframes have points of their own takes no Joins
  ([mask-path-keyframes.md](mask-path-keyframes.md)).
- **What a Join holds.** A point: at a turning point, on a mirror line, on
  two that cross, or at the image of another point of its path, and
  between two such points the curve too. A piece: one of the corners,
  edge middles or center of its box likewise, a shape's in parts of its
  Size, so a corner stays one as the shape grows; a clip moved by its
  Transform is held by a fixed place in its picture.
- **Another path's point** (`PatternOtherPaths`): the Join names that
  path by its effect (`path` in the file) and the point by its ID, which a
  path keeps once it has them, joined or not. Drawing works out one clip at
  a time, so a clip whose Joins go by other paths carries those clips'
  stacks (`PatternLattice.paths`), with their keyframes among the times it
  changes at. They are put into the `PatternPlane` as paths in the frame's
  pixels, and settled together, since each of two may go by the other. An
  edit of a held point or handle becomes an edit of the other path as well
  (`HandleContext.carries`), in one undo step. With the other path gone the
  point is where its own keyframes have it.
- **Releasing**: a drag with snapping lifted or off, Release Join in the
  control's menu and among VoiceOver's actions, and deleting the point,
  which says so. A mask that cuts a joined side leaves its Join: the
  point is still on its line, and Check reports what the mask opened.
- **Follow Art and Fit Cell to Art** leave joined art out, since it
  follows the cell. Follow Art's row goes when every clip has a Join.

## Decisions made here

- **An item of the project**, a timeline with privileges placed like
  footage, not an effect. It is fitted to the frame it is placed in, as
  footage is.
- **Three separate levels** of animation: Offset inside, Contents on the
  clip, the clip.
- **The home instance is centered in the bounds** at the home position,
  and Size grows about that center.
- **The designer is a mode of the window** that changes only the
  pattern, never what uses it, locks the pattern meanwhile, and shows
  the draft in other windows.
- **Clips brought in are copied**, separate from their originals.
- **A new pattern lasts a frame**, and only while it is empty: a least
  length would leave a gap in a shorter loop. Most patterns are still,
  and one that moves is given its frames. Lengths are counted in frames.
- **No Sound or Music area in a pattern**: it is made of pictures, and
  repeats, so it lies along no one part of a song.
- **Masking is set on the layer**, mixes the layer's result with what is
  below it, so blending, adjustments and transitions keep working, and
  is for every timeline.
- **No seams by construction**, not by hiding them: paths cut to the
  cell and joined, pictures shared out by points that each have one
  owner, the same points on both sides of a shared edge, alpha from a
  union, and sums finished in float.
- **Paths are joined in blocks** of whole pixels, for alpha, and filled
  again separately for color.
- **Instances are drawn directly**; a period picture only where it is
  exact, so there is one resampling.
- **Effects inside a pattern** keep the order of the stack; the layer is
  instanced just before the first that reads around a pixel or what is
  below.
- **A coloring is applied as an instance is sampled**, so the art is
  made once however many colorings there are.
- **Cells that would leave gaps can't be entered**, rather than being
  warned about.
- **Tiles shaped by overhang**, exact in every layout, rather than by
  edges to edit in pairs; the outline is derived and never on the
  render path.
- **One word for each idea**, as the [Glossary](#glossary) has them, and
  one set of modifiers: Shift is a drag's other way and Option is finer,
  as now, and Command lifts snapping. Arrows nudge and never snap.
- **A Join is kept by what it holds**, a path's points or a Position, so
  every edit of a clip carries it.
- **Snapping for the whole viewer**, one state with the timeline's.
- **After Its End is one setting** for patterns and animated pictures.
- **Paste keeps the project's pattern**; drags between projects are
  refused.
- **Mirror Tile stays** as the quick look it is.

## Not in this plan

- Finding the nearest tile to any drawing.
- Tilings that never repeat (Penrose), and curved space (Circle Limit).
- Instances playing at different times: the footage has to be read at
  each delay, as Echo does. Particles, each of an age of its own, are
  planned in [particle-systems.md](particle-systems.md). Instances changed by different amounts are
  in [pattern-ripples.md](pattern-ripples.md).
- Exporting one period as a picture that repeats by itself.
- Converting between color spaces in nested timelines, patterns
  included.
- A second cell shape per layout, where the group allows one.
- Rulers.