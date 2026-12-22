# Pattern Designer

Status: **planned**, nothing built. Tessellations and repeating patterns
as items of the project: a **pattern** is a timeline of its own whose
art repeats without end, made in a designer beside the Motion, Keyframe
and Mask Designers, and placed on the timeline as footage is. It brings
four things that are useful without it: a Solid generator, layers that
mask layers, snapping in the viewer, and animated GIFs. [Alternating
colors](#alternating-colors-to-be-designed) is wanted and still to be
designed.

## How the existing designers work

The Motion, Keyframe and Mask Designers share one shape, which this one
takes:

- Each opens on one clip, named at the click, and runs in a session of
  its own (`KeyframeDesignSession`, or `MotionDesignSession`).
- Changes reach the project as they are made, so the viewer and the
  timeline show them at once. The editor's history holds them back
  meanwhile (`ProjectHistory.beginSession`).
- A `DraftCard` rises along the bottom of the window with the designer's
  own controls. One rectangle of the surface, `DraftCard.liveFrame`,
  stays lit and takes clicks; the rest is dimmed.
- `KeyframeGraphHUDs` holds the one open designer. Opening another
  closes it.
- Undo and Redo work within the session. **Done** records its changes
  as one step in the editor's history; **Cancel** puts the clip back as
  it was when the designer opened, and leaves no step.
  ⌘Return is Done and ⌘. is Cancel; Escape only lets go of a drag or
  a selection.
- `ProjectState.lock` keeps the clip being edited from being changed
  elsewhere, in another window say, until the session ends.

Each of these has to grow for a session that holds a whole timeline;
[Issues expected](#issues-expected) says how.

## Glossary

Each has this one meaning here, in the interface and in the code, and
is one string key when a string catalog exists (a term may still take a
second form where a language needs one in a sentence).

| Word | Means |
| --- | --- |
| **Pattern** | The item in the project: a timeline with a cell and a layout. |
| **Pattern clip** | One placement of a pattern on a timeline. |
| **Art** | What is on the pattern's layers, drawn once by the person. |
| **Cell** | The canvas: the plain shape, such as a rectangle or hexagon, that the person sizes. |
| **Stagger**, **Lean** | The two ways a parallelogram cell departs from a rectangle: rows slid along by a fraction of the width, or the cell skewed so its sides lean. Either alone gives every parallelogram lattice; both are offered because they make different cells to draw in. |
| **Spacing** | Room kept between the art and the cell's edge when the cell is fitted to the art. Never a gap between cells. |
| **Instance** | One appearance of the art and its cell in the plane. The layout makes them all from one. |
| **Home instance** | The instance the person edits; the others follow it. |
| **Layout** | The rule that places the instances, chosen by name: Grid, Brick, Pinwheel. |
| **Symmetry** | Which slides, turns and flips a layout uses. There are 17, the wallpaper groups; layouts that differ only in their numbers, as Grid and Brick do, share one. |
| **Cut to Cell**, **Overhangs** | What a layer does at the edge of its cell: stop there, as a background does, or reach whole into the neighbouring instances. |
| **Tile** | The shape one instance really fills: its cell, as [reshaped](#sizing-the-cell-to-the-art) by art that overhangs it. With no overhang it is the cell. |
| **Stride** | One of the two slides the layout is built on: on Grid, the cell's two edges. Sliding the pattern by a whole stride leaves it looking the same. |
| **Period** | The block of instances the two strides span: the least that has to be drawn, since sliding it makes all the rest. |
| **Offset** | A move of all the instances together, set in the pattern: Position, Scale and Rotation in the pattern's own time. |
| **Contents** | The same move set on one pattern clip, in the clip's time. |
| **Bounds** | The edges of a pattern clip, which its contents fill. |
| **Still** | A pattern in which nothing changes with time, and so one with no end. |
| **Coloring** | One of the sets of colors that instances take turns in ([to be designed](#alternating-colors-to-be-designed)). |
| **Seam** | A line showing between two instances where the art should be unbroken. |
| **Mask layer** | A layer whose picture cuts another layer, in any timeline. |

So a layout places instances; each instance has a cell and fills a tile;
one or more instances make a period. On Grid a period is one instance,
on Pinwheel four, on Quarter Mirror eight, on Kaleidoscope twelve.

"Copy" is kept for its everyday sense, copying clips or files, and
"repeat" is only ever a verb. "Shift" is only ever the key.

## What is there already

| Asked for | Today | To do |
| --- | --- | --- |
| Shapes, text | Generators, as clips of their own | Nothing |
| Solid the size of the frame | A Rectangle starts at half the frame | [Solid](#solid) |
| Masks giving it a new shape | Path, Box and Ellipse Masks, Marquee, Lasso and Combined Mask work on shape clips | Their outline [isn't known](#issues-expected) to snap to |
| SVGs | Come in as sharp shape layers in their own colors; an SVG's own `<pattern>` is drawn black, its text left out | Nothing at first |
| Clips in the timeline | Copy and paste; V turns a clip off | Copying them into a new pattern in one go |
| Nested timelines | Any depth to 16, loops refused | Nothing |
| A layer masking another | **Not possible.** Matte cuts one clip with a picture dropped from the browser, which has no place, effects or keyframes in the timeline | [Layer masks](#layer-masks) |
| Snapping | Times snap in the timeline and Motion Designer (N). **Nothing snaps to a place in the viewer**, but the anchor to its own box | [Snapping](#snapping) |
| Animated GIF | Imports, but shows its **first frame** | [Formats](#formats) |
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
- Its canvas is the cell and one period around it, not the timeline's
  frame. Art outside that is lost, as art outside `canvasMargin` is in a
  timeline. Stills and footage dropped in are fitted to the cell, not
  the frame.

A pattern is **still** when no layer has keyframes, no layer holds video
or sound, no clip on it has a source with an end, and every pattern
inside it is still. A still pattern has no end, as a shape has none.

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
  it did, so a scroll set that way loops exactly. The group is closed at
  first, and its handle in the viewer is dashed, so it isn't taken for
  Transform's.
- **After Its End**: Loop (the default), Hold or Stop. A still pattern
  has no end and doesn't show this. Sound inside the pattern loops with
  it. Contents' keyframes count in the clip's time and run on through a
  loop.
- **Edit in Pattern Designer**, which double-clicking the clip does too.

Everything else is footage's: trims, speed, transitions, blending,
grading, keyframes, copying, and masking or being [a
mask](#layer-masks).

**Thumbnails.** The browser shows a pattern's first frame, finished. A
clip's filmstrip shows the finished pattern; in a loop the pictures are
made once and a mark shows each restart; after Hold the last picture
repeats, after Stop the strip is empty. A still clip repeats its one
picture.

**Between projects.** Copy and paste brings the clip's settings, the
pattern, every timeline and pattern it uses, and the media its clips
reference, copied or relinked into the library. A mask on the clip's
layer stays behind, since it belongs to the layer. Paste never
overwrites a pattern the project already has: if that version has
changed, the pasted clip shows the project's version and a note says
so, and **Paste as New Pattern** brings the other in beside it. Names
that collide are numbered as timelines' are. Dragging between projects
is refused with a note to copy and paste, because the app's drags carry
only an ID.

### The designer

It opens from a pattern in the browser or on the timeline, or from:

- **New Pattern** (Generators, the New Shape menu, the File menu): an
  empty one, its frame and rate those of the open timeline, with one
  Cut to Cell background layer and one layer for art.
- **New Pattern from Clips** in the menu of selected clips: they are
  copied in, separate from then on, with **Hide Originals** to turn off
  the ones they came from.

A `DraftCard` along the bottom holds the pattern's own timeline, with
its settings and their keyframes beside it. The viewer, browser,
inspector and effects panel stay lit and work on the pattern; the rest
is dimmed.

Along the top: play and step; **View** (Art, Art with Neighbours,
Pattern); snapping; Fit Cell to Art; Check; Cancel and Done. **Art with
Neighbours** is the default: the home instance at full strength and
those around it dimmed, changing as it is dragged. Pattern shows it
finished, drawn exactly as a pattern clip is. **Show Last Frame** puts
the last frame beside the first, for judging a loop.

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
  new one it leaves none. Files imported meanwhile stay in the library.
- Any other window showing a timeline that uses the pattern shows the
  draft while the session is open. There is one pattern.
- What does touch the timeline happens outside the session. New Pattern
  from Clips, hidden originals and all, is an ordinary step made before
  the designer opens, so Cancel leaves that pattern as first made and ⌘Z
  takes the step back. A new pattern is placed by dragging it in.

### Layouts

The layout places the instances, and so decides what shapes the cell can
have. A cell that would leave gaps can't be set: handles and fields
change only what is free.

| Cell shape | Free | Layouts | Group |
| --- | --- | --- | --- |
| Any parallelogram | Width, Height, Stagger, Lean | Grid, Brick, Half Drop, Half Turn | p1, p2 |
| Rectangle | Width, Height | Mirror, Glide, Mirror and Glide | pm, pg, cm, pmm, pmg, pgg, cmm |
| Square | Size | Pinwheel, Quarter Mirror | p4, p4m, p4g |
| Hexagon, opposite sides parallel | Width, Height | Hexagon | p1 |
| Regular hexagon, triangle, kite | Size | Three Turn, Six Turn, Kaleidoscope | p3, p3m1, p31m, p6, p6m |

All 17 symmetries come from one table, which gives each its two strides
and the turns and flips within a period. The layouts above are the ones
named so far; the rest are variants of the mirrored, glided and
three-turn ones. The menu shows a small picture of each layout with its
mirror lines and turning points drawn in, since those are what limit the
art. Brick is Grid with a Stagger of 50%, so the two share a symmetry.

### Sizing the cell to the art

- **Handles** on the cell's corners and edges, which snap to the art.
  On a layout with one free Size, a corner moves the whole cell; Shift
  there has nothing to free and does nothing.
- **Fit Cell to Art** makes the cell the rectangle round the art plus
  Spacing, or the nearest size the layout allows (the larger side, on a
  Square or Size layout), and says when it isn't exact.
- **Follow Art** keeps doing so as the art moves, instead of keyframes.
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
it does, the overlap is hatched, and instances stack in one fixed order:
the home instance on top, then its neighbours in the table's order. Two
consequences: art can't cross a mirror line, since it would meet its own
reflection there, so those edges of a tile stay straight; nor can it
cover a point the layout turns about. It can cross a glide axis, since
its glided image lies further along. To draw an edge by hand, draw a
shape across it with the pen.

The tile's outline is for the eye, for snapping and for Check; the
drawing never needs it. It is found from paths for vector art and from
alpha for the rest, cached, and made as a drag ends or in the
background, never on the render path.

Most drawings aren't the shape of a tile, and finding the nearest one
that is is [not in this plan](#not-in-this-plan).

### Over time

- The cell's Width, Height, Stagger, Lean, Spacing, the Offset's
  Position, Scale and Rotation, and the clip's Contents, are keyframed,
  with lanes, eases and the graph editor.
- The art's outline is taken each frame, so the tile changes shape as
  the art does.
- The layout itself is a choice and can't be keyframed. Grid, Brick and
  Half Drop differ only in the cell's numbers, so keyframing Stagger and
  Lean does blend one into another.
- **Check** looks through the pattern for gaps and overlaps and goes to
  the next frame with one, since art snapped at two keyframes can part
  between them. It looks at every frame of vector layers, and at
  keyframes and every eighth frame of footage, whose outline costs more.

### Handles and keys

The app's rules hold: Shift constrains, Option moves finer, Command
lifts snapping for the drag. Cells and Solids already size from their
center, so there is no "from center" modifier.

| Handle | Drag | Shift | Option |
| --- | --- | --- | --- |
| Cell corner | Width and Height | Keeps the proportions; on a Size layout, nothing | Finer |
| Cell edge | Width or Height | — | Finer |
| Cell Stagger, Lean | The one value | Snaps to 0, 25, 50% or 0°, 30°, 45° | Finer |
| Offset, Contents | Position | Along an axis or a stride | Finer |
| Scale corner, either move | Scale | Frees the proportions | Nothing |
| Rotation ring, either move | Rotation | Steps of 15° | Nothing |
| Solid corner, edge | Size | Keeps the proportions | Finer |

Option does nothing on Scale and Rotation, as on a clip's own handles
([viewer-handles.md](viewer-handles.md)).

The arrow keys move the selected handle by a pixel, or to the next snap
with snapping on; with Shift by ten pixels.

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
   Where the boundary is a straight cell edge, its coverage is found
   once and split: one side gets `c`, the other `1 − c`, which sum to
   one by construction and need no extra samples. Curved tile edges and
   the hard case below take several samples a pixel, averaged, which
   smooths the boundary without letting anything through: the average
   of opaque samples is opaque.
2. **Overhanging art is drawn whole**, over the neighbouring instances,
   so there is no edge at the cell to see.
3. **Art that meets itself edge to edge** in the next instance (a Solid
   the size of its cell, a puzzle shape from an SVG) is the hard case.
   Both sides of such an edge are filled from the same edge equation
   with the same tie rule, as a GPU fills two triangles on one edge, so
   rounding leaves nothing between. There is no overlap to hide it.
   Footage and stills have their outermost pixels carried on past their
   edge, since scaling would fade it.
4. **The period wraps.** Reading across its edge reads its other side.
   An effect inside a pattern that reads around a pixel, a blur or glow,
   reads wrapped, so a cut background blurs into its neighbours and not
   into nothing.
5. **Nothing is rounded to whole pixels.** A hexagon's height never is
   one, and rounding would make a gap in one row and an overlap in the
   next. Snapped art keeps its fraction.
6. **It is drawn once, at its final size and angle.** Offset, Contents
   and the clip's Transform join the pattern's geometry, as a shape's
   Transform does, and the period picture is drawn in that orientation;
   the wrap is then an affine modulo. The viewer's Half and Quarter draw
   it at that size, rather than scale a finished picture. There is one
   resampling, never two.
7. **Everything is float** until the final blend, so an average of
   opaque samples can't round down.

A feathered or see-through edge is still see-through: the person asked
for it. Check tells the two apart and names the layer. Frame blending
and motion blur, where the app has them, take their sub-frame samples by
the same rules.

What it costs is samples. How many are needed where boundaries are
curved, and whether only pixels near a boundary can have them, is
measured in the first build of it.

## Layer masks

For all timelines. A video layer can be **Masked By** another, from its
header's menu: **Layer Above**, or any other video layer in the
timeline. The mode is Matte's: Alpha, Luma, or either inverted.

- **The mask is a layer like any other**: its clips have their places in
  time, effects, Transform and keyframes, and what cuts is their
  finished picture. A pattern clip on it masks with its own three levels
  of animation. Its sound still plays.
- **What is cut** is the masked layer's finished picture: after each
  clip's own effects and Transform and after transitions between its
  own clips, before it is blended with what is below. Masking an
  adjustment layer limits where it adjusts. A transition then needs
  nothing kept apart.
- **The mask layer isn't drawn itself** while something uses it, and
  says so in its header; **Also Show** draws it too. Hidden with its
  eye, it masks nothing.
- One layer can mask several. Its picture is made once a frame and
  shared. A mask can be masked, but not in a circle; a project file that
  has one has the newest link dropped on loading, and says so.
  Deleting a mask layer leaves the others uncut.
- **Where it has no clip** it covers nothing, so what it masks is gone
  there, or whole when inverted. The masked layer's header says so over
  that stretch.
- An opaque pattern clip covers everything, so as a mask it wants Luma;
  one with gaps wants Alpha. The menu picks Luma when a mask has no
  gaps.

Both uses of a pattern then follow. Under a layer with a mask, it shows
through the hole. Used as a mask, it cuts what it masks to the shapes of
its art, one video running on across all the instances.

Matte stays, for a picture that belongs to one clip.

`TimelineLayer.mask` holds the mode and either `.above`, which follows
the layer when layers move, or a layer's ID, which stays put as an
adjustment's reach does. In `DrawClip` a masked layer's clips are
gathered into one node, the layer's composite, which the mask cuts;
everything that walks the tree has to count it: tracks, render keys,
animated ranges, memory, the nesting limits, and value drags. A masked
clip never passes straight through to an export.

## Snapping

For the viewer everywhere, not only here; the designer adds targets.

- **What moves**: the corners, edges, edge middles and center of the box
  being moved or resized, as it is turned, a path's points, and the
  cell's own handles.
- **What it snaps to**: the same places on the frame and on other
  visible layers; guides the person places; and in the designer the
  cell, the art in **neighbouring instances**, and the layout's mirror
  lines and turning points. The dragged art's own appearances in the
  neighbours move with it, so they aren't gathered as the others are:
  for each moving feature, its images under the layout's slides, turns
  and flips are tried at each step of the drag. Art meeting itself in
  the next instance is what closes a gap, so it wins ties.
- **Lines at any angle**, for hexagons and leaning cells: a point wins
  over a line, and two lines that cross make a point.
- It catches within 8 points on screen at any zoom, the anchor's own
  constant, and draws the line it caught on with what it is ("Edge of
  Leaf, next instance").
- The frame is held still during a drag, so targets taken from footage
  don't go stale.
- **N**, and a magnet button, turn it off and on; holding **Command**
  during a drag lifts it for that drag. In the designer one switch
  covers the picture and the card's timeline, so N never depends on
  which was clicked last. In the editor N stays the timeline's unless
  the viewer is the active panel.

`SpatialSnapping` (`Model/ViewerHandles`) is a plain function from the
moving features, the targets and the reach to a correction, so it is
tested without a view. Fixed targets are gathered once, as a drag
begins.

## Solid

`EffectKind.solid`, a generator: a Color, a Size that starts at the
timeline's frame, and Position. Size is set in the inspector and by the
handles; Transform's Scale is apart from it, so a mask on it keeps its
shape and place when Size changes, and follows its Position. It keeps
its size if the timeline's frame is changed later, and has **Fit to
Frame** in its menu. Rectangle stays, for corners and strokes.

## Formats

Checked with ImageIO on macOS 27.3, build 26C62, on 22 December 2026. The lowest
macOS the app runs on must be checked the same way before this ships:
what ImageIO makes of animated WebP, HEICS, `.ai` and `.apng` differs by
version.

- **Animated GIF, PNG, WebP and HEICS** become videos: a movie made once
  in the package's cache, as Matroska's reference movies are and thrown
  away by the same rule, in ProRes 4444, each frame as long as the file
  says (one under 20 ms as 100 ms, as browsers do). The movie's frames
  are uneven where the file's are; the pipeline has to take that, which
  `FrameIdentityTests` proves. They then trim, retime and preview as
  footage does. **Loop**, on by default for them, lets a clip run on
  past its end, as a [pattern's](#on-the-timeline) does. A file with one
  frame stays a still. A file whose movie would pass the cache's size
  limit is shown while it is made and refused past it.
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
its own; nothing on this path goes through Core Image, which would
resample unasked. In order: the art; its instances; the Offset; the
clip's Contents; the clip's Transform, taken from the stack; the clip's
bounds, cut in that final space; then the rest of its stack, transitions
and the layer mask.

1. **One period** is drawn into a picture, at the size and angle it ends
   up on screen. Each layer in turn, bottom first, is drawn in every
   instance that reaches the period, as one instanced draw with the
   instances' transforms. Layer by layer, not instance by instance, or
   one instance's background would cover art overhanging from the next.
2. **That picture fills the bounds**, by a small kernel that finds, for
   each sample, its place in the period. The cost of this doesn't grow
   with the number of instances.

A still pattern's period picture is kept, keyed on the pattern's own
render key, so only the clip's part is drawn again as it scrolls. A
period that won't fit a texture (`fitsTexture`) isn't made into a
picture: the instances in sight are drawn directly, by the same rules,
and the two give the same samples. The pattern's settings and the
clip's join the render key.

**Color.** The period's picture is in the pattern timeline's own encoded
values (Rec. 709, PQ or HLG), without color management, in half floats
with alpha premultiplied. Samples are averaged in those values. Footage
and stills are converted into them first, as in any timeline.

**Grading a pattern clip comes after its bounds are filled**, with the
rest of its stack, so it grades the finished pattern once. Grading on
the art inside comes before, and shows in every instance.

## The model

- `Timeline.pattern: PatternSetup?` makes a timeline a pattern: the
  layout, and the cell's and Offset's controls keyframed in the
  timeline's time. A layer's volume is keyframed so today
  (`AnimatedParameter.layerVolume`), so the lanes and graph editor have
  a way to reach it.
- A pattern clip keeps the source it would have, `.timeline(id)`. Some
  40 files ask what a clip's source is, for loops, uses, saving, sound
  and more. Each is checked rather than assumed, and these first:
  duration for clips with no end, filmstrips, sound extraction, Find
  Uses before a delete, paste between projects, and relinking.
- `TimelineClip.patternView`: Size, Contents and After Its End,
  keyframed in the clip's time as its anchor point is.
- `TimelineLayer.cellEdge`: `cut` or `overhangs`, used only in a
  pattern.
- `TimelineLayer.mask`, for any timeline.
- `PatternGeometry` (`Model/Patterns/`): the table of symmetries, the
  cells each layout allows, a tile's outline, which instance a point
  belongs to and the instances touching a rectangle. No UI, no drawing.
- The file format gains a required feature for each of these, so an
  older version of the app refuses the project rather than dropping
  masks or patterns without a word.

A script sees a pattern as a timeline with those settings.

## Alternating colors (to be designed)

**Wanted; how is open.** This section is the brief for whoever designs
it, not a plan.

The idea: instances take turns between two or more **colorings**, so
interlocking tiles stand apart, as Escher's light and dark birds do. The
art is drawn once, and a rule decides which coloring each instance has.

What is known:

- **It can't be any assignment.** To repeat, colorings must follow the
  symmetry: each of its slides, turns and flips either keeps them or
  swaps them consistently. These are the colored wallpaper groups, 46
  with two colors, more with three and four; each is a symmetry with a
  rule sending its moves to swaps of the colorings. The table of
  symmetries can list them.
- **The period may grow, or may not.** If a coloring is a tint, a hue
  shift or a lookup applied to the whole instance, the kernel that fills
  the bounds can read the instance's coloring from its place in the
  lattice and apply it as it samples: the period picture stays one
  period and only a small map of integers grows. If a coloring means
  other layers shown or each layer's fill swapped, the period itself
  has to hold every coloring, and strides get longer: a checkerboard of
  two on Grid is two instances, and layouts with turns take more. The
  memory used and the largest cell depend on which, so **this has to be
  settled before the drawing is built**, even if it ships later. The
  first family is the one to prefer.
- **Seams still rule.** Neighbouring instances of different colorings
  meet at a boundary, so a mistake in who owns a sample shows as a line
  of the wrong color.
- **Overhanging art keeps its home instance's coloring** where it
  reaches into a neighbour, which the drawing order gives for nothing;
  the cut background under it there has the neighbour's. That is the
  default unless the design finds a reason otherwise.

What to decide:

1. **What a coloring changes**: a tint over the instance, chosen colors
   swapped for others, a hue shift, each layer's fill, or other layers
   shown. Swapping suits flat shapes and SVGs, and footage may need
   another way. It should work on some layers and leave others alone.
2. **How a rule is offered**, by picture and name, so that instances
   sharing an edge differ where that is possible, and what is said where
   two colors can't do it, as with Hexagon, which needs three.
3. **How it animates**: keyframed colors, one coloring blending into
   another, and the turn order moving through the instances over time.
4. **Where it is set**: in the pattern, or also for one pattern clip, so
   one pattern can be used in two sets of colors.
5. **The number of colorings allowed**, from the memory it takes.

The answer should give the model, the additions to the table of
symmetries, the order of drawing, tests with known answers, and what it
changes above. Instances playing at different times or turned by
different amounts is [not in this plan](#not-in-this-plan): it would
mean a picture an instance, not one period.

## Issues expected

**The designer**

- `KeyframeDesignSession` holds one clip's effects; this needs a session
  holding a timeline. It is simpler for changing nothing else.
- The pattern may be open in another window, or in use where it can be
  seen. `ProjectState.lock` locks clips; it must learn to lock a
  timeline. Its clips elsewhere stay editable.
- `DraftCard.liveFrame` is one rectangle; four panels stay live here.
- The surface has to show the pattern while the card is up, and go back
  to the same timeline, playhead and selection after.
- `KeyframeGraphHUDs` holds one designer at a time: opening the Mask or
  Keyframe Designer from inside would close this one. At first both
  items are disabled here with the reason; masks are still drawn with
  the viewer's tools and set in the effects panel, and the effects
  panel adds and moves keyframes on the art as it does anywhere, so the
  art can be animated without the Keyframe Designer. A pattern inside a
  pattern is edited by finishing this one first.
- Deleting or renaming a pattern in use, or changing its frame rate, is
  refused or asked about, as for a timeline. A pattern placed in itself,
  at any depth, is refused as a timeline loop is.
- A 24p pattern on a 30p timeline falls between host frames at its loop
  point; nested timelines' rate conversion decides which frame shows.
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
- An adjustment clip in a pattern adjusts the art before it is repeated,
  reading the period wrapped. One over the pattern clip adjusts the
  finished picture.

**On the timeline**

- After Its End means a clip with no end, or one that starts again.
  Trimming, filmstrips, transitions, nested time and the composition's
  tracks each assume an end. GIFs need the same Loop, so it is one step,
  and a step of its own.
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

- Many small instances shimmer when they move. The period is drawn at
  the size it ends up and the kernel averages when a cell is a few
  pixels; 8 pixels is the smallest cell.
- A very large period is limited to what shows. `FrameMemory` and
  `fitsTexture` must count its picture and its samples.
- Layers times instances can be many drawings. Instances out of the
  period are skipped, and a layer's picture is drawn once and placed
  when nothing about it depends on the angle.
- Patterns in patterns multiply. They count toward `NestingLimit`.
- Alpha of exactly one is at the mercy of each GPU's fill rules, so the
  seam tests run on every GPU family the app supports.

## Accessibility

By [accessibility.md](accessibility.md): the cell is an element that
says its layout and size, with actions for each handle, and the arrows
move and size it by a pixel, or to the next snap with snapping on. What
a drag caught on is announced. Gaps and overlaps are hatched differently
as well as colored, and Check says how many there are and where. A
masked layer's header says what masks it, and a mask's what it masks.

## Testing

- **Seams**, first and always run: opaque art gives alpha of exactly one
  at every pixel, over a color that would show, for each layout, at many
  sizes, turns and fractional offsets and along a slow scroll; at Full,
  Half and Quarter; with cut layers, overhanging art and art that meets
  itself edge to edge, as shapes, stills and video; with a blur on a cut
  layer; through a pattern clip inside a nested timeline that is itself
  scaled and turned. One flat color stays that color, in the timeline's
  encoding. Drawing by period and drawing instances directly agree. A
  frame-time budget at 1080p and 4K is a number the tests enforce, not
  a judgment.
- **Geometry**: for all 17 symmetries, points tried at random belong to
  exactly one instance, those on a boundary included; every cell the
  handles allow leaves no gap; a tile has its cell's area while no art
  overlaps; art across a glide axis is allowed and across a mirror line
  refused.
- **Order**: a background never covers a neighbour's overhanging art.
- **Three levels**: some art moved, Offset moved, Contents moved and the
  clip moved, each alone and together, land where worked out by hand;
  Contents never bares an edge; one whole stride looks the same; Size
  keyframes don't slide the home instance.
- **Layer masks**: each mode; Layer Above after a reorder, and by ID
  after one; a mask moved, trimmed, with effects, masked itself; a
  transition between the masked layer's own clips, against a golden
  image; a gap; circles refused in the interface and broken on loading;
  the mask layer hidden; one mask on several layers drawn once; renders
  and exports the same as the viewer.
- **Snapping**: features and targets with known answers, at several
  zooms; a turned box's edges; lines at 60°; the dragged art's own
  images; ties; off with N and Command.
- **Handles and keys**: each row of the table, by real events.
- **Session**: after Cancel the project equals what it was; Done is one
  step, and no other timeline differs; edits made elsewhere meanwhile
  stay; New Pattern from Clips, open, Cancel, ⌘Z leaves the project as
  it was.
- **Import**: a GIF with uneven delays, one frame, transparency; a PDF
  exported at 4K stays sharp. `FrameIdentityTests` for video inside a
  pattern, looped and retimed, and for an uneven-frame movie.
- **Project**: save and load with every new field; an older version
  refuses the file and says why; paste between projects brings media and
  nested patterns; Paste as New Pattern; drags between projects
  refused.
- **Real events** and **snapshots** of the card, its menu item included.

## Building it

Each step leaves the app working, and the first four are useful alone.

1. **Solid.** Beside it, a throwaway spike of step 7 (Grid, one cut and
   one overhanging layer, scrolling) against the seam tests, so the
   sampling cost is known before the model takes any shape.
2. **Layer masks.**
3. **Formats**: animated pictures as videos, `.apng`, PDF and `.ai`
   pages.
4. **Loop**, for them and for patterns: clips with no end, through
   trims, filmstrips, transitions and nested time.
5. **Snapping in the viewer**, with the magnet, N and Command.
6. **The geometry**, in the model alone, with its tests. The
   [colors](#alternating-colors-to-be-designed) are designed by now.
7. **Drawing without seams**: Grid, Brick, Half Drop and Hexagon, with
   its tests, before any interface. It goes no further until they pass
   within the frame-time budget.
8. **Pattern clips**: patterns in the browser and on the timeline, Size,
   Contents and After Its End, saving, exporting, paste between
   projects.
9. **The other layouts**, Cut to Cell and Overhangs, tiles.
10. **The designer**: session, lock, live panels, the views, New Pattern
    and New Pattern from Clips.
11. **In the designer**: cell handles, snapping to neighbouring
    instances, mirror lines and turning points, Fit Cell to Art and
    Follow Art, then Check.
12. **Alternating colors**, as designed.

## Decisions made here

- **An item of the project**, a timeline with privileges placed like
  footage, not an effect.
- **Three separate levels** of animation: Offset inside, Contents on the
  clip, the clip.
- **The home instance is centered in the bounds** at zero, and Size
  grows about that center.
- **The designer changes only the pattern**, never what uses it, and
  other windows show the draft.
- **Clips brought in are copied**, separate from their originals.
- **Masking is set on the layer**, cuts the layer's finished picture,
  and works in every timeline.
- **No seams by construction**, not by hiding them: split coverage on
  straight edges, one fill rule on shared edges, no overlap, float
  throughout.
- **One resampling**: the period is drawn at its final size and angle.
- **Effects inside a pattern read the period wrapped.**
- **Cells that would leave gaps can't be entered**, rather than being
  warned about.
- **Tiles shaped by overhang**, exact in every layout, rather than by
  edges to edit in pairs; the outline is derived and never on the
  render path.
- **One word for each idea**, as the [Glossary](#glossary) has them, and
  the app's modifiers: Shift constrains, Option is finer, Command lifts
  snapping.
- **Snapping for the whole viewer**, not a private one.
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