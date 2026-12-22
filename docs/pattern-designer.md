# Pattern Designer

Status: **planned**, nothing built. Tessellations and repeating patterns
as items of the project: a **pattern** is a timeline of its own whose
art repeats without end, made in a designer beside the Motion, Keyframe
and Mask Designers, and placed on the timeline as footage is. It brings
five things that are useful without it: a Solid generator, layers that
mask layers, animated pictures as video, clips that run on past their
end, and snapping in the viewer. [Alternating
colors](#alternating-colors) has its first decision made and the rest
still to design.

Spelling is American throughout, as the app's is: color, neighbor.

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
| **Cell** | The canvas: the plain shape, such as a rectangle or hexagon, that the person sizes. One instance's room, not the lattice's unit cell of crystallography, which is the Period here. |
| **Stagger**, **Lean** | The two ways a parallelogram cell departs from a rectangle: rows slid along by a fraction of the width, or columns down by a fraction of the height, which is Stagger with its **axis**; or the cell skewed so its sides lean. Either alone gives every parallelogram lattice; both are offered because they make different cells to draw in. |
| **Spacing** | Room kept between the art and the cell's edge by Fit Cell to Art and Follow Art. Never a gap between cells. |
| **Instance** | One appearance of the art and its cell in the plane. The layout makes them all from one. |
| **Home instance** | The instance the person edits; the others follow it. |
| **Layout** | The rule that places the instances, chosen by name: Grid, Brick, Pinwheel. |
| **Symmetry** | Which slides, turns and flips a layout uses. There are 17, the wallpaper groups; layouts that differ only in their numbers, as Grid and Brick do, share one. |
| **Cut to Cell**, **Overhangs** | What a layer does at the edge of its cell: stop there, as a background does, or reach whole into the neighboring instances. |
| **Tile** | The shape one instance really fills: its cell, as [reshaped](#sizing-the-cell-to-the-art) by art that overhangs it. With no overhang it is the cell. |
| **Stride** | One of the two slides the layout is built on: on Grid, the cell's two edges. Sliding the art by a whole stride leaves it where it was. Where there are colorings, a stride of the colored pattern may be several of these. |
| **Period** | The block of instances the two strides span: sliding it makes all the rest. |
| **Join** | A point or edge of the art held to a mirror line, a turning point, or its own image in the next instance. Made when a snap to one of those is accepted and kept in the model, so both sides of a shared edge come from one line. |
| **Offset** | A move of all the instances together, set in the pattern: Position, Scale and Rotation in the pattern's own time. |
| **Contents** | The same move set on one pattern clip, in the clip's time. |
| **Bounds** | The edges of a pattern clip, which its contents fill. |
| **Still** | A pattern whose picture doesn't depend on time, and so one with no end. |
| **Coloring** | One of the sets of colors that instances take turns in ([in part designed](#alternating-colors)). |
| **Seam** | A line showing between two instances where the art should be unbroken. |
| **Mask layer** | A layer whose picture cuts another layer, in any timeline. |
| **Guide** | A line the person places in the viewer to snap to. |

So a layout places instances; each instance has a cell and fills a tile;
one or more instances make a period. On Grid a period is one instance,
on Pinwheel four, on Quarter Mirror eight, on Kaleidoscope twelve.

"Copy" is kept for its everyday sense, copying clips or files, and
"repeat" is only ever a verb. "Shift" is only ever the key. "Loop" alone
is a value of After Its End; the stretch of a timeline that playback
goes round is always "loop region", as in
[loop-region.md](loop-region.md).

## What is there already

| Asked for | Today | To do |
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
| Animated GIF | Imports, but shows its **first frame** | [Formats](#formats) |
| A clip past its end | Every clip ends; trims, filmstrips, transitions and nested time assume it | [After Its End](#on-the-timeline) |
| Repeating | Mirror Tile, an effect: squares only, of the finished picture, cut at its edges | [Drawing](#drawing-it) |

## What the person sees

### A pattern

A pattern is listed in the browser's Timelines tab with a symbol of its
own, and dragged from there onto any video layer. Inside, it is a
timeline with privileges:

- Its layers hold the **art**: anything a timeline takes, at its own
  times, frame for frame. Video on them plays in every instance.
- Its **cell** is the canvas, drawn over the art with handles.
- It has settings a timeline doesn't: its [layout](#layouts), the cell's
  size and shape, and its Offset. All but the layout have keyframes, in
  the pattern's own time, and they loop with it.
- Its canvas is the home instance's cell and the neighbors that touch
  it, not the timeline's frame. Art outside that is lost, as art outside
  `canvasMargin` is in a timeline. Stills and footage dropped in are
  fitted inside the cell, whole, not the frame.
- **Its pixels are the pixels of the timeline it is placed in.** A
  pattern has a rate, and a frame size that only sets defaults: the
  first cell, a Solid's size, a Fit to Frame. A cell 200 pixels wide is
  200 pixels wide in a 1080p timeline and in a 4K one, so it looks half
  as large there, as a Solid does. Nothing is scaled to fit a frame.

A pattern is **still** when its picture doesn't depend on time: its
render key has no time in it. That is so when no layer has keyframes,
the cell and Offset have none, no clip holds video, sound, a source with
an end, an effect or generator that reads time, or a keyframed mask, and
every timeline and pattern inside it is still. A still pattern has no
end, as a shape has none.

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

With Offset and Contents both at zero, the home instance's cell is
centered in the bounds. Size grows the bounds about that center, so a
Size keyframe never slides the pattern.

### On the timeline

The clip's **Pattern** group in the inspector, whose keyframes are the
effects panel's as for shapes and text, pinned above the stack:

- **Size** of its bounds: the frame's at first, and resized rather than
  scaled, as a Solid is. The pattern fills it however large it is. It
  keeps its size if the timeline's frame is changed later, and has
  **Fit to Frame** in its menu, as a Solid has.
- **Contents**: Position, Scale and Rotation. Position is in pixels or
  in **strides**. Moved by a whole number of strides a pattern looks as
  it did, so a scroll set that way loops exactly. Where the pattern has
  colorings, the unit is a stride of the colored pattern: two cells on a
  two-color checkerboard. The group is closed at first, and its handle
  in the viewer is dashed, so it isn't taken for Transform's.
- **After Its End**: Loop (the default), Hold or Stop. A still pattern
  has no end and doesn't show this. Under Loop, sound inside the
  pattern loops with it; under Hold and Stop it is silent after the
  end. Contents' keyframes count in the clip's time and run on through
  a loop. Animated pictures brought in as video have the same setting,
  with the same three values.
- **Edit in Pattern Designer**, which double-clicking the clip does too.

A still pattern dragged in takes the length a shape does. Everything
else is footage's: trims, speed, transitions, blending, grading,
keyframes, copying, and masking or being [a mask](#layer-masks).

**Thumbnails.** The browser shows a pattern's first frame, finished. A
clip's filmstrip shows the finished pattern; in a loop the pictures are
made once and a mark shows each restart; after Hold the last picture
repeats, after Stop the strip is empty. A still clip repeats its one
picture.

**Between projects.** Copy and paste brings the clip's settings, the
pattern, every timeline and pattern it uses, and the media its clips
reference (`PasteSources`). At the next save, media inside the other
project's package is copied into this one's, and media that project
referenced in place stays where it is, as for any pasted clip. A mask on
the clip's layer stays behind, since it belongs to the layer. Paste
never overwrites a pattern the project already has: if that version has
changed, the pasted clip shows the project's version and a note says so,
and **Paste as New Pattern** brings the other in beside it. The copy
carries the whole timeline, so whether it has changed is asked by
comparing the two (`==`, which leaves out the edit count in
`Timeline.version`), along with the timelines inside them. Timelines are
told apart by ID and may share a name, so a paste leaves names alone;
Paste as New Pattern makes new IDs, and adds a number to the name so the
two can be told apart in the browser. Dragging between projects is
refused with a note to copy and paste, because the app's drags carry
only IDs and times, which mean nothing to a project without the item.

### The designer

It opens from a pattern in the browser or on the timeline, or from:

- **New Pattern** (Generators, the New Shape menu, the File menu): an
  empty one, its defaults those of the open timeline, with one Cut to
  Cell background layer and one layer for art.
- **New Pattern from Clips** in the menu of selected clips: they are
  copied in, separate from then on, with **Hide Originals** to turn off
  the ones they came from. The copies keep their times relative to one
  another, slid so the earliest starts at zero. The frame's center
  becomes the cell's center, so a clip's Transform means what it did.
  The lowest layer becomes Cut to Cell, the rest Overhangs. Fit Cell to
  Art is run once on the result.

The designer is a **mode of the window**. The card (`DraftCard`) along
the bottom holds the pattern's own timeline, with its settings and
their keyframes beside it, in place of the editor's timeline. The
viewer, browser, inspector and effects panel stay lit and work on the
pattern; the editor's transport, timeline tools and project-wide menus
are dimmed. What is live is a set of panels the mode names, not a
rectangle given to the card.

Along the top: play and step; **View** (Art, Art with Neighbors,
Pattern); snapping; Fit Cell to Art; Check; Cancel and Done. **Art with
Neighbors** is the default: the home instance at full strength and
those around it dimmed, changing as it is dragged, drawn by the same
rules and in the same order as the finished pattern, so what wins an
overlap there wins in the pattern. Pattern shows it finished, drawn
exactly as a pattern clip is. **Show Last Frame** puts the last frame
beside the first, for judging a loop.

### Undo, Done and Cancel

The designer changes the pattern and nothing else: no pattern clip and
no timeline that uses it. That makes each of them simple:

- **Undo and Redo** go through the designer's own steps, in an
  `UndoManager` of the session's own that the Edit menu follows.
- **Done** keeps the pattern in the project. In the editor's history it
  is one step, "Edit Pattern" or "New Pattern". If the pattern's length
  changed, pattern clips keep their trims and After Its End covers the
  rest.
- **Cancel** puts the pattern back as it was, from a deep copy of the
  timeline and its `PatternSetup` taken when the session opened; for a
  new one it leaves none.
- **The one exception**: files imported during the session stay in the
  library, since the browser is live. Done doesn't record them as part
  of its step and Cancel doesn't remove them; they are imports like any
  other, with their own steps.
- Any other window showing a timeline that uses the pattern shows the
  draft while the session is open. There is one pattern.
- **The pattern is locked** while the session is open
  (`ProjectState.lock` learns to lock a timeline): another window can't
  edit it, delete it, change its rate, or delete a media file its clips
  use. Its clips on other timelines stay editable.
- What does touch the timeline happens outside the session. New Pattern
  from Clips, hidden originals and all, is an ordinary step made before
  the designer opens, so Cancel leaves that pattern as first made and ⌘Z
  takes the step back. A new pattern is placed by dragging it in after
  Done; the draft is never placed.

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
| Grid, Brick, Half Drop | Any parallelogram | Width, Height, Stagger with its axis, Lean | p1 |
| Half Turn | Any parallelogram | Width, Height, Stagger, Lean | p2 |
| Hexagon | Hexagon, opposite sides parallel | Width, Height | p1 or p2, chosen |
| Mirror, Glide, Mirror and Glide | Rectangle | Width, Height | pm, pg, cm, pmm, pmg, pgg, cmm |
| Pinwheel, Quarter Mirror | Square | Size | p4, p4g |
| Not named yet | Right triangle, two equal sides | Size | p4m |
| Three Turn | Regular hexagon | Size | p3 |
| Six Turn, Three Mirror | Equilateral triangle | Size | p6, p3m1 |
| Not named yet | Triangle of 30°, 30°, 120° | Size | p31m |
| Kaleidoscope | Triangle of 30°, 60°, 90° | Size | p6m |

Brick is Grid with a row Stagger of 50%, Half Drop is Grid with a
column Stagger of 50%, so the three share a symmetry. p4m has mirrors
on every side of its triangle and so no square cell; p4g has them on
two sides of its square, the other two meeting at a turning point. The
menu shows a small picture of each layout with its mirror lines and
turning points drawn in, since those are what limit the art.

### Sizing the cell to the art

- **Handles** on the cell's corners and edges, which snap to the art.
  On a layout with one free Size, a corner moves the whole cell; Shift
  there has nothing to free and does nothing.
- **Fit Cell to Art** makes the cell the smallest of the layout's shape
  that holds the art plus Spacing, and says when the layout's free
  values couldn't make it exact (a Size layout fits the larger side).
- **Follow Art** keeps doing so as the art moves, instead of keyframes.
  During a drag the cell is held still, so the art snaps to a cell that
  doesn't move under it; the cell follows when the drag ends.
- **The art reshapes the cell into a tile.** Each layer is **Cut to
  Cell** (a background) or **Overhangs** (the default for art). Art that
  overhangs one edge pushes the tile out there, and in on the matching
  side, as the cut-and-slide way of making an Escher tile by hand does.
  The cell itself stays plain, with its handles; the tile is drawn over
  it as an outline.

That last needs no solving. With the cell `C`, the home instance's
overhanging art `A`, and the same art in every other instance `gA`, the
tile is

    (C − every gA) ∪ A

Tiles of this shape fit together exactly, in every layout, so long as
`A` doesn't overlap any `gA`, its own slide by a stride included. Where
it does, the overlap is hatched and reported by Check, and the instance
drawn later wins: instances are drawn in the order the table gives,
later over earlier, and across the period's edge in the same order
continued, so the rule is the same in every view and in the finished
pattern. Two consequences: art can't cross a mirror line, since it
would meet its own reflection there, so those edges of a tile stay
straight; nor can it cover a point the layout turns about. It can cross
a glide axis, since its glided image lies further along. To draw an
edge by hand, draw a shape across it with the pen.

**Joins.** When a snap to a mirror line, a turning point, or the art's
own image in the next instance is accepted, the model keeps it as a
Join, not as a number: this point lies on that line; this edge is the
image of that one. The geometry then makes both sides of a shared edge
from one line in the lattice's own coordinates, so they agree to the
bit, which the [fill rule](#no-seams) needs. A Join is released by
moving the point away with snapping lifted. Art that only happens to
lie near such a line, with no Join, is drawn where it is, and Check
reports the gap or overlap as it would any other.

The tile's outline is for the eye, for snapping and for Check; the
drawing never needs it. It is found from paths for vector art and from
alpha for the rest, cached, and made as a drag ends or in the
background at low priority, never on the render path.

Most drawings aren't the shape of a tile, and finding the nearest one
that is is [not in this plan](#not-in-this-plan).

### Over time

- The cell's Width, Height, Stagger, Lean, the Offset's Position, Scale
  and Rotation, and the clip's Contents, are keyframed, with lanes,
  eases and the graph editor. Spacing isn't: it is a setting of Fit
  Cell to Art and Follow Art.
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

Shift constrains and Option moves finer, as on the app's other handles.
Command lifts snapping for the drag, which is new: the timeline's
snapping has no key to hold, and Option, which stops the anchor catching
on its box, already means finer. It lifts snapping when it is pressed
with the drag under way. Held as the press begins it keeps the meanings
it has: with the arrow it adds a path's point to those picked, and with
the pen it is the arrow for as long as it is held
([pen-tool.md](pen-tool.md)). A drag begun so snaps as any other, until
Command is let go and pressed again. Cells and Solids already size from
their center, so there is no "from center" modifier.

| Handle | Drag | Shift | Option |
| --- | --- | --- | --- |
| Cell corner | Width and Height | Keeps the proportions; on a Size layout, nothing | Finer |
| Cell edge | Width or Height | — | Finer |
| Cell Stagger, Lean | The one value | Snaps to 0, 25, 50% or 0°, 30°, 45° | Finer |
| Offset, Contents | Position | Along an axis or a stride, whichever is nearer the drag | Finer |
| Scale corner, either move | Scale | Frees the proportions | Nothing |
| Rotation ring, either move | Rotation | Steps of 15° | Nothing |
| Solid corner, edge | Size | Keeps the proportions | Finer |

Option does nothing on Scale and Rotation, as on a clip's own handles
([viewer-handles.md](viewer-handles.md)).

The arrow keys move the selected handle by a pixel; with Shift by ten,
with Option by a tenth. They never snap: snapping is for drags, so a
nudge of one pixel is always possible without touching N.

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

1. **Cells have no edges to smooth.** A cut layer is drawn uncut, past
   its cell. Each sample of the picture is then given to exactly one
   instance, by a rule in which a boundary belongs to one side only.
   Where the boundary is a straight cell edge, its coverage `c` is found
   once and split: one side gets `c`, the other `1 − c`, formed from the
   same `c` so they sum to one. At a cell corner, where three or four
   cells meet inside one pixel, pairwise splits don't compose, so the
   pixel is divided among them by the exact area of each cell's part of
   it, which still sums to one. Curved tile edges take several samples a
   pixel, averaged, which smooths the boundary without letting anything
   through: the average of opaque samples is opaque.
2. **Overhanging art is drawn whole**, over the neighboring instances,
   so there is no edge at the cell to see.
3. **Art that meets itself edge to edge** in the next instance (a Solid
   the size of its cell, a puzzle shape from an SVG) is the hard case. A
   Join makes both sides one edge in lattice coordinates, so the two
   copies are the same line and not two lines a few ulps apart, which a
   translation by a float stride or a turn of 60° would otherwise leave
   them. Then either of two fills closes it, and the
   [spike](#building-it) picks: **a union fill**, in which every copy of
   the layer's path within the picture is joined into one `CGPath` and
   filled once with the nonzero rule, so coverage is of the union and
   not the sum of the copies, and overlaps don't double ([Filling
   paths](#drawing-it) has its conditions); or a Metal fill in which
   both sides are filled from the same edge equation with the same tie
   rule, as a GPU fills two triangles on one edge. The union fill is
   tried first because it is the renderer the app already has. Two
   subpaths of different fills meeting inside one shape smooth apart
   today, as a shape clip, and are not made worse here. Footage and
   stills have their outermost pixels carried on past their edge, since
   scaling would fade it.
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
   that, and only sharpness is lost. Of the clip's own stack, the
   Transforms that come before any other effect join the geometry. One
   further down works on the finished picture, as the order of the stack
   asks and as on every other clip.
7. **Coverage and the blend are in 32-bit float**, however the pictures
   are stored: `c` and `1 − c` are formed and summed in float, so an
   average of opaque samples can't round down. The test of a seam is
   that alpha is the largest value the output's format holds, since
   that is what every format and GPU can deliver and what shows.

A feathered or see-through edge is still see-through: the person asked
for it. Check tells the two apart and names the layer. Frame blending
and motion blur, where the app has them, take their sub-frame samples by
the same rules.

What it costs is samples. How many are needed where boundaries are
curved, and whether only pixels near a boundary can have them, is
measured in the spike.

## Layer masks

For all timelines. A video layer can be **Masked By** another, from its
header's menu: **Layer Above**, or any other video layer in the
timeline. The mode is Matte's: Alpha, Luma, or either inverted.

- **The mask is a layer like any other**: its clips have their places in
  time, effects, Transform and keyframes, and what cuts is their
  finished picture. A pattern clip on it masks with its own three levels
  of animation. Its sound still plays, and its header says so.
- **What is cut** is what the masked layer does to the picture: its
  clips are drawn over what is below as if there were no mask, and the
  mask then mixes that with what was below. With `B` the picture below,
  `D` the picture with the layer drawn over it and `m` the mask, the
  result is `B(1 − m) + D·m`, premultiplied. For a layer that only
  covers what is below, this is exactly its picture with its alpha cut.
- **Why it is mixed rather than cut first.** Three things in a layer
  read what is below them: a Blending step, which is part of a clip's
  own stack; an adjustment clip; and a transition drawn from two whole
  pictures. Drawn alone over nothing, the layer would give them nothing
  to read, and Multiply under a mask would look like Normal. Mixed
  after, all three look as they do unmasked, and masking an adjustment
  limits where it adjusts.
- **Layer Above** means the nearest video layer above; audio layers are
  skipped, and a layer with none above can't choose it.
- **The mask layer isn't drawn itself** while something uses it, and
  says so in its header; **Also Show** draws it too. Hidden with its
  eye, it masks nothing. Its clips' thumbnails and filmstrips, and the
  masked layer's, show the clips unmasked.
- One layer can mask several. Its picture is made once a frame and
  shared. A mask can be masked, but not in a circle: the menu doesn't
  offer it, and a file that has one, as only a hand edit makes, is
  refused with the layer named, as a timeline that contains itself is.
  Deleting a mask layer leaves the others uncut.
- **Where it has no clip** it covers nothing, so what it masks is gone
  there, or whole when inverted. The masked layer's header says so over
  that stretch.
- An opaque pattern clip covers everything, so as a mask it wants Luma;
  one with gaps wants Alpha. The menu picks Luma when the mask layer's
  clips are known to be opaque at the time it is chosen: a Solid, a
  pattern whose cut background fills its cell. Footage isn't analyzed.

Both uses of a pattern then follow. Under a layer with a mask, it shows
through the hole. Used as a mask, it cuts what it masks to the shapes of
its art, one video running on across all the instances.

Matte stays, for a picture that belongs to one clip.

`TimelineLayer.mask` holds the mode and either `.above`, which follows
the layer when layers move, or a layer's ID, which stays put as an
adjustment's reach does. In `DrawClip` a masked layer's clips are
gathered into one node, which draws them over what is below and mixes by
the mask; everything that walks the tree has to count it: tracks, render
keys, animated ranges, memory, the nesting limits, and value drags. A
masked clip never passes straight through to an export.

## Snapping

For the viewer everywhere, not only here; the designer adds targets.

- **What moves**: the corners, edges, edge middles and center of the box
  being moved or resized, as it is turned, a path's points, and the
  cell's own handles.
- **What it snaps to**: the same places on the frame and on other
  visible layers; guides; and in the designer the cell, the art in
  **neighboring instances**, and the layout's mirror lines and turning
  points.
- **Guides** are new: dragged out from the viewer's edges, saved with
  the timeline, hidden and shown from the View menu, removed by
  dragging them off. No rulers at first.
- **The dragged art's own images** move with it, so they can't be
  gathered as fixed targets. Let `f` and `h` be features of the dragged
  art, the same one or two, `d` the drag, and `g` a move of the layout
  whose turn or flip alone is `R`. They meet when `f + d = g(h + d)`, so
  `(I − R)d = gh − f`. For a turn that is one point. For a mirror `I −
  R` has rank one, so it is a line, or nothing where the two can't meet;
  a glide never brings a feature to its own image. For a slide `R` is
  `I` and `d` drops out: the art and its slid image move together, and
  no drag of the whole brings them nearer. What closes a gap across a
  slide is moving one part against the rest, by resizing or by a single
  point or edge, and then the image of the part that stays is a fixed
  target like any other. `SpatialSnapping` takes the group elements as
  inputs, not points worked out from them. Art meeting itself in the
  next instance is what closes a gap, so it wins ties, and an accepted
  snap of this kind makes a Join.
- **Lines at any angle**, for hexagons and leaning cells: a point wins
  over a line, and two lines that cross make a point.
- It catches within 8 points on screen at any zoom, the anchor's own
  constant, and draws the line it caught on with what it is ("Edge of
  Leaf, next instance").
- The frame is held still during a drag, so targets taken from footage
  don't go stale.
- **One switch.** Snapping is one state for the app, shown by a magnet
  button and toggled by **N** wherever the key lands; pressing
  **Command** [during a drag](#handles-and-keys) lifts it while it is
  held. It is the preference the timeline and the graph editors' loop
  bars read already (`Preferences.snapping`), kept for the app rather
  than in a project, so N never depends on which panel was clicked last.

`SpatialSnapping` (`Model/ViewerHandles`) is a plain function from the
moving features, the targets, the group elements and the reach to a
correction, so it is tested without a view. Fixed targets are gathered
once, as a drag begins.

## Solid

`EffectKind.solid`, a generator: a Color, a Size that starts at the
timeline's frame, and Position. Size is set in the inspector and by the
handles; Transform's Scale is apart from it, so a mask on it keeps its
shape and place when Size changes, and follows its Position. It keeps
its size if the timeline's frame is changed later, and has **Fit to
Frame** in its menu. Rectangle stays, for corners and strokes.

## Formats

Checked with ImageIO on macOS 27.3, build 26C62, on 22 December 2026.
The lowest macOS the app runs on must be checked the same way before
this ships: what ImageIO makes of animated WebP, HEICS, `.ai` and
`.apng` differs by version.

- **Animated GIF, PNG, WebP and HEICS** become videos: a movie made once
  in the package's cache, as Matroska's reference movies are and
  deleted, as they are, when a project is opened and no asset uses it,
  each frame as long as the file says (one under 20 ms as 100 ms, as
  browsers do). The movie's frames are uneven where the file's are; the
  pipeline has to take that, which `FrameIdentityTests` proves. They
  then trim, retime and preview as footage does, with **After Its End**
  as a pattern clip has. A file with one frame stays a still. A file's
  own loop count is ignored; After Its End decides.
- **Size.** A reference movie holds no frames and is a few megabytes, so
  that folder has no size cap (only `Renders/` has); these movies hold
  every frame, and in ProRes 4444 a ten-second 1080p file is well over
  a hundred megabytes. Step 3 measures two ways before the cap is set:
  the movie, in ProRes 4444 where the file has transparency and HEVC
  otherwise; and no movie, a frame provider over `CGImageSource`, which
  gives frames and their delays in place. The movie leaves the pipeline
  as it is; the provider is small but is a new kind of source for every
  file that reads one. Whichever is chosen, a limit is set, past which a
  file is refused with the reason.
- **Partial frames.** GIF and APNG frames may cover only part of the
  picture and say how the last is disposed; the tests hold files that
  rely on each disposal, since ImageIO's handling of them has differed
  by version.
- **`.apng`** isn't a type macOS knows, so such a file is refused today;
  it is read as PNG by its extension.
- **PDF** isn't taken today: its first page, or one asked for, drawn at
  the size it is needed, as an SVG is, so it stays sharp at any export
  size; as paths, like SVG, later.
- **`.ai`** passes the import filter, since macOS calls it an image, but
  ImageIO can't read it. Most hold a PDF, and are read as one; the
  others are refused with what to save instead. **EPS** is refused the
  same way.
- JPEG XL, AVIF, PSD, EXR and TGA are readable as stills already.

GIFs already in a project stay stills until imported again; **Reimport
as Video** in the clip's menu does it in place.

## Drawing it

A group (`GroupDraw`) that knows its pattern, drawn in Metal by code of
its own. In order: the art; its instances; the Offset; the clip's
Contents; the clip's Transform, taken from the stack; the clip's bounds,
cut in that final space; then the rest of its stack, transitions and the
layer mask.

**Instances are drawn directly into the bounds.** Each layer in turn,
bottom first, is drawn in every instance that reaches the bounds, as
one instanced draw with the instances' transforms, onto the timeline's
pixels at the final size and angle. Layer by layer, not instance by
instance, or one instance's background would cover art overhanging from
the next. The cost of a layer is the bounds' area times its overdraw,
not the number of instances: a thousand small instances cost what one
layer covering the bounds costs, plus the samples the boundaries take.

**A period picture is kept only when it is exact.** The alternative,
one period drawn once and a kernel reading it by an affine modulo,
reads the period at fractional texels wherever a stride isn't a whole
number of output pixels, which is nearly always; that is a second
resampling, and its phase changes across the picture and along a
scroll, which is the shimmer. So a period picture is made only when
both strides, after the final transform, are whole output pixels in
both axes. Then the kernel's reads land on whole texels, the picture is
the same as the direct draw to the bit, and a still pattern keeps it
keyed on the pattern's render key and that transform. Otherwise a still
pattern keeps each layer's picture, keyed the same way, and the
instanced draws place them each frame. A layer's picture can be made
once and placed only when its placement is by whole pixels; a
fractional placement is a draw.

**Too small to see.** The smallest cell is 8 pixels on the timeline's
pixels, after every scale. Below that the bounds are filled with the
period's average color, flat, since drawing it would only shimmer.

**Where it sits in the compositor.** The compositor builds each frame as
one Core Image graph: every clip's picture, stack and transition is a
`CIImage`, and the app's own Metal code (blending, grading) runs inside
it as compute kernels (`CIImageProcessorKernel`, as `BlendProcessor`
is). The pattern is one more such stage. Between its input and its
output Core Image isn't asked to move or scale anything: the art's
pictures come in already at the size and angle they end up, whole pixels
to whole pixels, and the finished picture goes out in the frame's own
pixels. Any other handover would be a second resampling.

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
of a pixel. Curves, strokes and speed weren't tried. It has two
conditions:

- **Every copy runs the same way round.** A flip reverses a path's
  direction, and under the nonzero rule two overlapping copies of
  opposite direction cancel: the same trial gave an alpha of 0 over the
  whole overlap. So flipped copies are reversed before they are joined,
  and a path filled by the even-odd rule is first made into one that
  isn't.
- **It gives coverage, not color.** One fill has one color, so where
  instances differ, by a [coloring](#alternating-colors) or a gradient
  of their own, the union of all the copies gives the alpha, and each
  color comes from a fill of the copies that have it: at each pixel the
  colors are averaged by their own coverage and the average given the
  union's alpha. A boundary between two colors then blends them and lets
  nothing through. That is a fill more for each coloring.

If the spike finds the union fill fails the seam tests, or is too slow
for a path repeated hundreds of times, a Metal fill with hard shared
edges and several samples a pixel is written instead: outlines,
strokes, holes and gradients, first for flat fills; the app has compute
pipelines but no render pipeline yet, so that is a renderer to write.
Art that doesn't meet itself keeps the Core Graphics picture, whose
smoothed edges lie over other art or are meant to show.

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
reads around a pixel** (blur, glow, sharpen, a distortion), or after the
whole stack when none does.

- **Before that point** the effects work on the art once, and every
  instance has the result. A gradient or a vignette is in the layer's
  own space, as its Transform is, so each instance has its own.
- **From that point on** they work on the layer's **instanced** picture,
  so what is read across a cell edge is the neighbor as it really is: on
  Grid a slide of the same picture, on Pinwheel a turn of it, which the
  layer's own canvas can't supply. A gradient or a vignette here is
  still each instance's own, worked out at each pixel from its place in
  the instance that has it.
- **That picture is on the output's own pixels**, and covers the bounds
  with room around them for what the effects read, filled with the
  instances that lie there. It isn't one period made to wrap: a stride
  is seldom a whole number of pixels, so reading a wrapped period would
  be a second resampling. Its cost is a picture the size of the bounds
  for each layer that needs one, which `FrameMemory` counts.
- **Adjustment clips** adjust the instanced result of the layers below
  them, in such a picture. One over the pattern clip adjusts the
  finished picture.
- **Layer masks inside a pattern** cut with the mask layer's instanced
  picture, by the same mixing as anywhere.
- **An effect with a direction**, a motion blur say, has that one
  direction over the instanced picture, so on a layout with turns or
  flips the pattern still repeats by its strides but the instances no
  longer match when turned. The effects panel notes it.

The effects panel draws a line where the layer is instanced. It is there
to read, not a barrier: dragging an effect past it reorders the stack as
always, and the line moves to suit.

## The model

- `Timeline.pattern: PatternSetup?` makes a timeline a pattern: the
  layout, and the cell's and Offset's controls keyframed in the
  timeline's time. A layer's volume is keyframed so today
  (`AnimatedParameter.layerVolume`), so the lanes and graph editor have
  a way to reach it. Joins live here, as relations between a layer's
  path points and the layout's lines and moves.
- A pattern clip keeps the source it would have, `.timeline(id)`. Some
  70 files read a clip's source, for loops, uses, saving, sound and
  more. Each is checked rather than assumed, and these first: duration
  for clips with no end, filmstrips, sound extraction, Find All
  and the question before a delete, paste between projects, and locating
  missing files.
- `TimelineClip.patternPlacement`: Size, Contents and After Its End,
  keyframed in the clip's time as its anchor point is. After Its End is
  shared with clips of animated pictures.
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
  with masks or patterns rather than dropping them, and still opens one
  without.

A script sees a pattern as a timeline with those settings.

## Alternating colors

Instances take turns between two or more **colorings**, so interlocking
tiles stand apart, as Escher's light and dark birds do. The art is
drawn once, and a rule decides which coloring each instance has.

**Decided now, because the drawing depends on it:** a coloring is
something applied to a whole instance as it is sampled, a tint, a hue
shift or a lookup, and not other layers shown or fills swapped. So the
art is still made once, and what grows is a fill for each coloring where
[paths are joined](#drawing-it), and a small map from an instance's
place in the lattice to its coloring, which `PatternGeometry` gives and
the draw reads. Footage can only be tinted or looked up anyway, which
settles it the same way. A coloring can be applied to some layers and
leave others alone, by a switch on the layer. The draw takes the map
from the first build, with one coloring, so nothing is rebuilt when more
come.

What else is known:

- **It can't be any assignment.** To repeat, colorings must follow the
  symmetry: each of its slides, turns and flips either keeps them or
  swaps them consistently. These are the colored wallpaper groups, 46
  with two colors, 23 with three and 96 with four; each is a symmetry
  with a rule sending its moves to swaps of the colorings. The table of
  symmetries lists them.
- **Strides lengthen for the person, not the drawing.** A stride of the
  colored pattern may be several of the lattice's; Contents in strides,
  its snaps and "one stride looks the same" read the coloring's
  lattice.
- **Seams still rule.** Neighboring instances of different colorings
  meet at a boundary, so a mistake in who owns a sample shows as a line
  of the wrong color.
- **Overhanging art keeps its home instance's coloring** where it
  reaches into a neighbor, which the drawing order gives for nothing;
  the cut background under it there has the neighbor's. Overlap between
  two copies of different colorings is a different error from overlap
  of the same, and is hatched its own way.

What to decide, the brief for whoever designs it:

1. **What a coloring is made of**: a tint, chosen colors swapped for
   others, a hue shift, a lookup, and how it is edited.
2. **How a rule is offered**, by picture and name, so that instances
   sharing an edge differ where that is possible, and what is said where
   two colors can't do it, as with Hexagon, which needs three.
3. **How it animates**: keyframed colors, one coloring blending into
   another, and the turn order moving through the instances over time.
4. **Where it is set**: in the pattern, or also for one pattern clip, so
   one pattern can be used in two sets of colors.
5. **The number of colorings allowed.**

The answer should give the model, the additions to the table of
symmetries, tests with known answers, and what it changes above.
Instances playing at different times or turned by different amounts is
[not in this plan](#not-in-this-plan): it would mean a picture an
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
- `KeyframeGraphHUDs` holds one designer at a time: opening the Mask or
  Keyframe Designer from inside would close this one. At first both
  items are disabled here with the reason; masks are still drawn with
  the viewer's tools and set in the effects panel, and the effects
  panel adds and moves keyframes on the art as it does anywhere, so the
  art can be animated without the Keyframe Designer. A pattern inside a
  pattern is edited by finishing this one first.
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
  to half a pixel beside a hexagon. A snapped value keeps its fraction.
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
- A Join on a point that a later edit deletes, or on a path a mask
  cuts, has to be released and said.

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
  pattern should warn. Converting is outside this plan.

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
- The union fill joins a path repeated once an instance; a path of a
  thousand points in a hundred instances is a hundred thousand points
  for Core Graphics each frame. The spike measures where that stops
  being cheaper than a Metal fill.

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
  turned. One flat color stays that color, in the timeline's encoding.
  The direct draw and the period picture, where it is exact, agree to
  the bit. A frame-time budget at 1080p and 4K is a number the tests
  enforce, written here once the spike has it: ___ ms at 1080p, ___ ms
  at 4K, on the slowest machine the app supports.
- **Geometry**: for all 17 symmetries, points tried at random belong to
  exactly one instance, those on a boundary included; every cell the
  handles allow leaves no gap; a tile has its cell's area while no art
  overlaps; art across a glide axis is allowed and across a mirror line
  refused; a Joined edge and its image are one line to the bit after a
  turn of 60° and a flip; the instance-to-coloring map follows each
  colored group's rule.
- **Order**: a background never covers a neighbor's overhanging art;
  where art overlaps its own image the later instance wins, the same in
  Art with Neighbors and in the finished pattern.
- **Three levels**: some art moved, Offset moved, Contents moved and the
  clip moved, each alone and together, land where worked out by hand;
  Contents never bares an edge; one whole stride, of the colored
  pattern where there is one, looks the same; Size keyframes don't
  slide the home instance.
- **Effects inside**: on Grid and on Pinwheel against golden images,
  with a grade above a blur and below it, which differ; a gradient is
  per instance; a blur reads a turned neighbor.
- **Layer masks**: each mode; a mask that covers everything changes
  nothing, with each blend mode, an adjustment and a two-picture
  transition on the masked layer; Layer Above after a reorder, over an
  audio layer, and by ID after a reorder; a mask moved, trimmed, with
  effects, masked itself; a transition between the masked layer's own
  clips, against a golden image; a gap; circles refused in the interface
  and on loading, with the layer named; the mask layer hidden; one mask
  on several layers drawn once; renders and exports the same as the
  viewer.
- **Snapping**: features and targets with known answers, at several
  zooms; a turned box's edges; lines at 60°; the dragged art's own
  images under a turn and a mirror; none offered for a slide or a glide
  of the whole; an edge resized to the slid image of the opposite one;
  ties; guides; one state for viewer and timeline; off with N and
  Command; a drag begun with Command held, by the arrow and by the pen,
  snaps until it is pressed again; Command-click still adds to a
  selection.
- **Handles and keys**: each row of the table, by real events; arrows
  nudge by a pixel with snapping on.
- **Session**: after Cancel the project equals what it was, imports
  aside; Done is one step, and no other timeline differs; edits made
  elsewhere meanwhile stay; the lock refuses an edit, a deletion and a
  rate change from another window; New Pattern from Clips, open,
  Cancel, ⌘Z leaves the project as it was, and the copies' times and
  transforms are as said.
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

1. **Solid**, and beside it a throwaway **spike** of the drawing, Grid
   only, with one cut and one overhanging layer, scrolling, and a flat
   shape meeting itself through a Join, run against the seam tests at
   fractional strides. It answers, with numbers: whether the union fill
   in Core Graphics passes, and at how many points per frame it stops
   being cheaper than a Metal fill; what the direct instanced draw costs
   at 1080p and 4K with a hundred instances and with ten thousand, which
   sets the frame-time budget; and how many samples the corner and
   curved-edge cases need. The spike has two colorings from the start,
   since a union gives coverage and not color, and a flipped copy that
   overlaps one that isn't. Nothing of the model is shaped until these
   are known.
2. **Layer masks.**
3. **Formats**: animated pictures as videos, by movie or by provider as
   measured, `.apng`, PDF and `.ai` pages.
4. **After Its End**, for them and for patterns: clips with no end,
   through trims, filmstrips, transitions and nested time.
5. **Snapping in the viewer**, with guides, the magnet, N and Command.
6. **The geometry**, in the model alone, with its tests: symmetries,
   cells, Joins, the coloring map.
7. **Drawing without seams**: the chosen fill, then Grid, Brick, Half
   Drop and Hexagon, with its tests, before any interface. It goes no
   further until they pass within the frame-time budget.
8. **Pattern clips**: patterns in the browser and on the timeline, Size,
   Contents and After Its End, saving, exporting, paste between
   projects. What ships here has the Grid-family layouts only.
9. **The other layouts**, Cut to Cell and Overhangs, tiles, effects
   inside a pattern.
10. **The designer**: the window mode, session, lock, live panels, the
    views, New Pattern and New Pattern from Clips.
11. **In the designer**: cell handles, snapping to neighboring
    instances, mirror lines and turning points with Joins, Fit Cell to
    Art and Follow Art, then Check.
12. **Alternating colors**, as designed.

## Decisions made here

- **An item of the project**, a timeline with privileges placed like
  footage, not an effect. Its pixels are its host's.
- **Three separate levels** of animation: Offset inside, Contents on the
  clip, the clip.
- **The home instance is centered in the bounds** at zero, and Size
  grows about that center.
- **The designer is a mode of the window** that changes only the
  pattern, never what uses it, locks the pattern meanwhile, and shows
  the draft in other windows.
- **Clips brought in are copied**, separate from their originals.
- **Masking is set on the layer**, mixes the layer's result with what is
  below it, so blending, adjustments and transitions keep working, and
  is for every timeline.
- **No seams by construction**, not by hiding them: split coverage on
  straight edges and exact areas at corners, one line for both sides of
  a shared edge through a Join, no overlap, float coverage and blend.
- **Instances are drawn directly**; a period picture only where it is
  exact, so there is one resampling.
- **Effects inside a pattern** keep the order of the stack; the layer is
  instanced just before the first that reads around a pixel.
- **A coloring is applied as an instance is sampled**, so the drawing
  never holds more than one copy of the art.
- **Cells that would leave gaps can't be entered**, rather than being
  warned about.
- **Tiles shaped by overhang**, exact in every layout, rather than by
  edges to edit in pairs; the outline is derived and never on the
  render path.
- **One word for each idea**, as the [Glossary](#glossary) has them, and
  one set of modifiers: Shift constrains and Option is finer, as now,
  and Command lifts snapping. Arrows nudge and never snap.
- **Snapping for the whole viewer**, one state with the timeline's.
- **After Its End is one setting** for patterns and animated pictures.
- **Paste keeps the project's pattern**; drags between projects are
  refused.
- **Mirror Tile stays** as the quick look it is.

## Not in this plan

- Finding the nearest tile to any drawing.
- Tilings that never repeat (Penrose), and curved space (Circle Limit).
- Instances playing at different times or turned by different amounts:
  the footage has to be read at each delay, as Echo does, and the
  period is no longer one picture.
- Exporting one period as a picture that repeats by itself.
- Converting between color spaces in nested timelines, patterns
  included.
- A second cell shape per layout, where the group allows one.
- Rulers.