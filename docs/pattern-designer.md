# Pattern Designer

Status: **planned**, nothing built. Tessellations and repeating patterns
as items of the project: a **pattern** is a timeline of its own whose
art repeats without end, made in a designer beside the Motion, Keyframe
and Mask Designers, and placed on the timeline as footage is. It brings
four things that are useful without it: a Solid generator, layers that
mask layers, snapping in the viewer, and animated GIFs. [Alternating
colors](#alternating-colors-to-be-designed) is wanted and still to be
designed.

## Glossary

Each has this one meaning here, in the interface and in the code.

| Word | Means |
| --- | --- |
| **Pattern** | The item in the project: a timeline with a cell and a layout. |
| **Pattern clip** | One placement of a pattern on a timeline. |
| **Art** | What is on the pattern's layers, drawn once by the person. |
| **Cell** | The canvas: the plain shape, such as a rectangle or hexagon, that the person sizes. |
| **Instance** | One appearance of the art and its cell in the plane. The layout makes them all from one. |
| **Home instance** | The instance the person edits; the others follow it. |
| **Layout** | The rule that places the instances, chosen by name: Grid, Brick, Pinwheel. |
| **Symmetry** | Which slides, turns and flips a layout uses. There are 17; layouts that differ only in their numbers, as Grid and Brick do, share one. |
| **Cut to Cell**, **Overhangs** | What a layer does at the edge of its cell: stop there, as a background does, or reach whole into the neighbouring instances. |
| **Tile** | The shape one instance really fills: its cell, as [reshaped](#sizing-the-cell-to-the-art) by art that overhangs it. With no overhang it is the cell. |
| **Stride** | One of the two shortest slides after which the pattern looks the same. |
| **Period** | The block of instances the two strides span: the least that has to be drawn, since sliding it makes all the rest. |
| **Contents** | All the instances together, moved as one. |
| **Bounds** | The edges of a pattern clip, which its contents fill. |
| **Coloring** | One of the sets of colors that instances take turns in ([to be designed](#alternating-colors-to-be-designed)). |
| **Seam** | A line showing between two instances where the art should be unbroken. |
| **Mask layer** | A layer whose picture cuts another layer, in any timeline. |

So a layout places instances; each instance has a cell and fills a tile;
one or more instances make a period. On Grid a period is one instance,
on Kaleidoscope twelve.

"Copy" is kept for its everyday sense, copying clips or files, and
"repeat" is only ever a verb.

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
  size and shape, and a move of its contents. All but the layout have
  keyframes, in the pattern's own time.

Used twice, it is one pattern: a change to it shows in both pattern
clips, as for any timeline. Duplicate makes another pattern to vary.

### Three places to animate

Each works on what the one before made, and none changes another's
keyframes:

| Where | What moves | Set in |
| --- | --- | --- |
| **Inside the pattern** | Any of the art, in every instance at once; the cell; or the contents | The designer |
| **Contents**, on the pattern clip | The contents, within the clip's bounds, which stay put | The clip's Pattern settings |
| **The pattern clip** | The clip with its bounds: Transform, effects, masks, transitions | The clip's effect stack, as footage |

So a scroll can be made in the designer, where every pattern clip has
it, or in one clip's Contents, or both, which add up. Moving the clip
instead carries its bounds into view, as moving footage does.

### On the timeline

The clip's **Pattern** group in the inspector, whose keyframes are the
effects panel's as for shapes and text, pinned above the stack:

- **Size** of its bounds: the frame's at first, and resized rather than
  scaled, as a Solid is. The pattern fills it however large it is.
- **Contents**: Position, Scale and Rotation. Position is in pixels or
  in **strides**. Moved by a whole number of strides a pattern looks as
  it did, so a scroll set that way loops exactly.
- **After Its End**: Loop (the default), Hold or Stop. A pattern in
  which nothing changes has no end, as a shape has none. Contents'
  keyframes count in the clip's time and run on through a loop.
- **Edit in Pattern Designer**, which double-clicking the clip does too.

Everything else is footage's: trims, speed, transitions, blending,
grading, keyframes, copying, and masking or being [a
mask](#layer-masks).

### The designer

It opens from a pattern in the browser or on the timeline, or from:

- **New Pattern** (Generators, the New Shape menu, the File menu): an
  empty one, its frame and rate those of the open timeline.
- **New Pattern from Clips** in the menu of selected clips: they are
  copied in, separate from then on, with **Hide Originals** to turn off
  the ones they came from.

A `DraftCard` along the bottom, as the others, holding the pattern's own
timeline, with its settings and their keyframes beside it. The viewer,
browser, inspector and effects panel stay lit and work on the pattern;
the rest is dimmed.

Along the top: play and step; **View** (Art, Art with Neighbours,
Pattern); snapping; Fit Cell to Art; Check; Cancel and Done. **Art with
Neighbours** is the default: the home instance at full strength and
those around it dimmed, changing as it is dragged. Pattern shows it
finished, drawn exactly as a pattern clip is.

### Undo, Done and Cancel

The designer changes the pattern and nothing else: no pattern clip and
no timeline that uses it. That makes each of them simple:

- **Undo and Redo** go through the designer's own steps.
- **Done** keeps the pattern in the project. In the editor's history it
  is one step, "Edit Pattern" or "New Pattern".
- **Cancel** puts the pattern back as it was, or, for a new one, leaves
  none. Files imported meanwhile stay in the library.
- What does touch the timeline happens outside the session. New Pattern
  from Clips, hidden originals and all, is an ordinary step made before
  the designer opens, so Cancel leaves that pattern as first made and ⌘Z
  takes the step back. A new pattern is placed by dragging it in.

### Layouts

The layout places the instances, and so decides what shapes the cell can
have. A cell that would leave gaps can't be set: handles and fields
change only what is free.

| Cell shape | Free | Layouts |
| --- | --- | --- |
| Any parallelogram | Width, Height, Shift, Lean | Grid, Brick, Half Drop, Half Turn |
| Rectangle | Width, Height | Mirror, Glide, Mirror and Glide |
| Square | Size | Pinwheel, Quarter Mirror |
| Hexagon, triangle, kite | Size | Hexagon, Three Turn, Six Turn, Kaleidoscope |

All 17 symmetries come from one table, which gives each its two strides
and the turns and flips within a period. The layouts above are the ones
named so far, and cover most of them; the rest are variants of the
mirrored, glided and three-turn ones. The menu shows a small picture of
each layout. Brick is Grid with a Shift of 50%, so the two share a
symmetry.

### Sizing the cell to the art

- **Handles** on the cell's corners and edges, which snap to the art.
- **Fit Cell to Art** makes the cell the rectangle round the art plus
  Spacing, or the nearest size the layout allows, and says when it isn't
  exact.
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
`A` doesn't overlap any `gA`. Where it does, the overlap is hatched, and
instances stack in one fixed order. Two consequences: art can't cross a
mirror line, since it would meet its own reflection there, so those
edges of a tile stay straight; nor can it cover a point the layout turns
about. To draw an edge by hand, draw a shape across it with the pen.

Most drawings aren't the shape of a tile, and finding the nearest one
that is is [not in this plan](#not-in-this-plan).

### Over time

- The cell's Width, Height, Shift, Lean, Spacing and Offset, and the
  Contents' Position, Scale and Rotation, are keyframed, with lanes,
  eases and the graph editor.
- The art's outline is taken each frame, so the tile changes shape as
  the art does.
- The layout itself is a choice and can't be keyframed. Grid, Brick and
  Half Drop differ only in the cell's numbers, so keyframing Shift and
  Lean does blend one into another.
- **Check** looks through the pattern for gaps and overlaps and goes to
  the next frame with one, since art snapped at two keyframes can part
  between them.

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
   Several samples a pixel are averaged, which smooths the boundary
   between two instances without letting anything through: the average
   of opaque samples is opaque.
2. **Overhanging art is drawn whole**, over the neighbouring instances,
   so there is no edge at the cell to see.
3. **Art that meets itself edge to edge** in the next instance (a Solid
   the size of its cell, a puzzle shape from an SVG) is the hard case.
   Such edges are sampled hard and averaged the same way, not smoothed
   one by one, and overlapped by about a hundredth of a pixel so
   rounding leaves nothing between. Footage and stills have their
   outermost pixels carried on past their edge for this, since scaling
   would fade it.
4. **The period wraps.** Reading across its edge reads its other side.
5. **Nothing is rounded to whole pixels.** A hexagon's height never is
   one, and rounding would make a gap in one row and an overlap in the
   next. Snapped art keeps its fraction.
6. **It is drawn once, at its final size.** The clip's Transform joins
   the pattern's geometry, as a shape's does, and the viewer's Half and
   Quarter draw it at that size, rather than scale a finished picture.

A feathered or see-through edge is still see-through: the person asked
for it. Check tells the two apart and names the layer.

What it costs is samples. How many are needed, and whether only pixels
near a boundary between instances can have them, is measured in the
first build of it.

## Layer masks

For all timelines. A video layer can be **Masked By** another, from its
header's menu: **Layer Above**, or any other video layer in the
timeline. The mode is Matte's: Alpha, Luma, or either inverted.

- **The mask is a layer like any other**: its clips have their places in
  time, effects, Transform and keyframes, and what cuts is their
  finished picture. A pattern clip on it masks with its own three levels
  of animation.
- **What is cut** is everything on the masked layer, after each clip's
  own effects and Transform and before it is blended with what is below.
  Masking an adjustment layer limits where it adjusts.
- **The mask layer isn't drawn itself** while something uses it, and
  says so in its header; **Also Show** draws it too. Hidden with its
  eye, it masks nothing.
- One layer can mask several. A mask can be masked, but not in a circle.
  Deleting it leaves the others uncut.
- **Where it has no clip** it covers nothing, so what it masks is gone
  there, or whole when inverted.
- An opaque pattern clip covers everything, so as a mask it wants Luma;
  one with gaps wants Alpha. The menu picks Luma when a mask has no
  gaps.

Both uses of a pattern then follow. Under a layer with a mask, it shows
through the hole. Used as a mask, it cuts what it masks to the shapes of
its art, one video running on across all the instances.

Matte stays, for a picture that belongs to one clip.

`TimelineLayer.mask` holds the layer's ID and the mode, by ID as an
adjustment's reach is, so it stays put when layers move. In `DrawClip`
the mask's clips are kept with each clip they cut, and everything that
walks the tree has to count them: tracks, render keys, animated ranges,
memory, the nesting limits, and value drags. A masked clip never passes
straight through to an export.

## Snapping

For the viewer everywhere, not only here; the designer adds targets.

- **What moves**: the corners, edges, edge middles and center of the box
  being moved or resized, a path's points, and the cell's own handles.
- **What it snaps to**: the same places on the frame and on other
  visible layers; guides the person places; and in the designer the
  cell, the art in **neighbouring instances** (the dragged art's own
  appearances included), and the layout's mirror lines and turning
  points. Art meeting itself in the next instance is what closes a gap,
  so it wins ties.
- **Lines at any angle**, for hexagons and leaning cells: a point wins
  over a line, and two lines that cross make a point.
- It catches within 8 points on screen at any zoom, as the anchor does,
  and draws the line it caught on with what it is ("Edge of Leaf, next
  instance").
- **N**, and a magnet button, turn it off and on; holding **Command**
  during a drag lifts it for that drag. In the designer one switch
  covers the picture and the card's timeline, so N never depends on
  which was clicked last. In the editor N stays the timeline's unless
  the viewer is the active panel.

`SpatialSnapping` (`Model/ViewerHandles`) is a plain function from the
moving features, the targets and the reach to a correction, so it is
tested without a view. Targets are gathered once, as a drag begins.

## Solid

`EffectKind.solid`, a generator: a Color, a Size that starts at the
timeline's frame, and Position. Size is set in the inspector and by the
handles; Transform's Scale is apart from it, so a mask on it keeps its
shape and place when Size changes. It keeps its size if the timeline's
frame is changed later, and has **Fit to Frame** in its menu. Rectangle
stays, for corners and strokes.

## Formats

Checked with ImageIO on this Mac (macOS 27.3):

- **Animated GIF, PNG, WebP and HEICS** become videos: a movie made once
  in the package's cache, as Matroska's reference movies are, in ProRes
  4444, each frame as long as the file says (one under 20 ms as 100 ms,
  as browsers do). They then trim, retime and preview as footage does.
  **Loop**, on by default for them, lets a clip run on past its end, as
  a [pattern's](#on-the-timeline) does. A file with one frame stays a
  still.
- **`.apng`** isn't a type macOS knows, so such a file is refused today;
  it is read as PNG by its extension.
- **PDF** isn't taken today: its first page, or one asked for, as a
  still at first; as paths, like SVG, later.
- **`.ai`** passes the import filter, since macOS calls it an image, but
  ImageIO can't read it. Most hold a PDF, and are read as one; the
  others are refused with what to save instead. **EPS** is refused the
  same way.
- JPEG XL, AVIF, PSD, EXR and TGA are readable as stills already.

GIFs already in a project stay stills until imported again.

## Drawing it

A group (`GroupDraw`) that knows its pattern, drawn by code of its own
in Swift. In order: the art; its instances; the pattern's Contents
settings; the clip's Contents settings; the clip's bounds; then its
stack, transitions and layer mask.

1. **One period** is drawn into a picture, at the size it ends up on
   screen. Each layer in turn, bottom first, is drawn in every instance
   that reaches the period. Layer by layer, not instance by instance, or
   one instance's background would cover art overhanging from the next.
2. **That picture fills the bounds**, by a small kernel that finds, for
   each sample, its place in the period. The cost of this doesn't grow
   with the number of instances.

A period larger than the frame isn't made into a picture: the few
instances in sight are drawn directly, by the same rules. The pattern's
settings and the clip's join the render key.

## The model

- `Timeline.pattern: PatternSetup?` makes a timeline a pattern: the
  layout, and the cell's and Contents' controls keyframed in the
  timeline's time. A layer's volume is keyframed so today
  (`AnimatedParameter.layerVolume`), so the lanes and graph editor have
  a way to reach it.
- A pattern clip keeps the source it would have, `.timeline(id)`. Some
  40 files ask what a clip's source is, for loops, uses, saving, sound
  and more, and are right for a pattern as they are.
- `TimelineClip.patternView`: Size, Contents and After Its End,
  keyframed in the clip's time as its anchor point is.
- `TimelineLayer.cellEdge`: `cut` or `overhangs`, used only in a
  pattern.
- `TimelineLayer.mask`, for any timeline.
- `PatternGeometry` (`Model/Patterns/`): the table of symmetries, the
  cells each layout allows, a tile's outline, which instance a point
  belongs to and the instances touching a rectangle. No UI, no drawing.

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
  swaps them consistently. For a given symmetry and number of colorings
  there are only certain ways, which the table of symmetries could list.
- **The period grows.** A stride has to bring the same colorings back,
  so strides get longer. A checkerboard of two on Grid makes a period of
  two instances instead of one; more colorings, or a layout with turns,
  take more. The memory used and the largest cell depend on it, so
  **this has to be settled before the drawing is built**, even if it
  ships later.
- **Seams still rule.** Neighbouring instances of different colorings
  meet at a boundary, so a mistake in who owns a sample shows as a line
  of the wrong color.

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
4. **Overhanging art**: it keeps its own instance's coloring where it
   reaches into a neighbour, and what that means for a cut background
   under it.
5. **Where it is set**: in the pattern, or also for one pattern clip, so
   one pattern can be used in two sets of colors.
6. **The number of colorings allowed**, from the memory it takes, and
   whether to draw each coloring once or color while filling the bounds
   from the period.
7. **Whether the same rule** should later carry more than color, such as
   instances playing at different times or turned by different amounts.

The answer should give the model, the additions to the table of
symmetries, the order of drawing, tests with known answers, and what it
changes above.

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
  the viewer's tools and set in the effects panel. A pattern inside a
  pattern is edited by finishing this one first.
- Deleting a pattern in use is refused or asked about, as for a
  timeline.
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
- Footage and stills are fitted to the pattern's frame, so changing that
  frame would resize them. The cell changes; the frame never does by
  itself. Art more than half a frame outside is lost (`canvasMargin`).
- Turning a clip off silences its linked sound. Hide Originals therefore
  detaches the sound first and hides only the picture. Copies come in
  without sound; sound put in a pattern plays once, not once an
  instance.
- An adjustment clip in a pattern adjusts the art before it is repeated,
  so a blur there doesn't take in neighbouring instances. One over the
  pattern clip does.

**On the timeline**

- After Its End means a clip with no end, or one that starts again.
  Trimming, filmstrips, transitions, nested time and the composition's
  tracks each assume an end. GIFs need the same Loop, so it is one step.
- A loop is only smooth if the pattern ends as it began. The designer
  shows its last frame beside its first when asked, and doesn't fix it.
- Two Scales (Contents' and the clip's Transform) and two Positions are
  easy to mix up. The viewer's handles move the clip; Contents has one
  of its own, shown while its group is picked.
- A transition drawn from two whole pictures works on what is already
  mixed with the layers below, so it needs the mask kept apart.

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
  itself edge to edge, as shapes, stills and video. One flat color stays
  that color. Drawing by period and drawing instances directly agree.
- **Geometry**: for all 17 symmetries, points tried at random belong to
  exactly one instance, those on a boundary included; every cell the
  handles allow leaves no gap; a tile has its cell's area while no art
  overlaps.
- **Order**: a background never covers a neighbour's overhanging art.
- **Three levels**: some art moved, Contents moved and the clip moved,
  each alone and together, land where worked out by hand; Contents never
  bares an edge; one whole stride looks the same.
- **Layer masks**: each mode; a mask moved, trimmed, with effects,
  masked itself; a gap; circles refused; the mask layer hidden; renders
  and exports the same as the viewer.
- **Snapping**: features and targets with known answers, at several
  zooms; lines at 60°; ties; off with N and Command.
- **Session**: after Cancel the project equals what it was; Done is one
  step, and no other timeline differs; edits made elsewhere meanwhile
  stay.
- **Import**: a GIF with uneven delays, one frame, transparency.
  `FrameIdentityTests` for video inside a pattern, looped and retimed.
- **Real events** and **snapshots** of the card, its menu item included;
  frame times at 1080p and 4K in a release build.

## Building it

Each step leaves the app working, and the first four are useful alone.

1. **Solid.**
2. **Layer masks.**
3. **Formats**: animated pictures as videos, `.apng`, PDF and `.ai`
   pages. Then Loop, for them and for patterns.
4. **Snapping in the viewer**, with the magnet, N and Command.
5. **The geometry**, in the model alone, with its tests. The
   [colors](#alternating-colors-to-be-designed) are designed by now.
6. **Drawing without seams**: Grid, Brick, Half Drop and Hexagon, with
   its tests, before any interface. It goes no further until they pass
   at a speed that plays.
7. **Pattern clips**: patterns in the browser and on the timeline, Size,
   Contents and After Its End, saving, exporting.
8. **The other layouts**, Cut to Cell and Overhangs, tiles.
9. **The designer**: session, lock, live panels, the views, New Pattern
   and New Pattern from Clips.
10. **In the designer**: cell handles, snapping to neighbouring
    instances, mirror lines and turning points, Fit Cell to Art and
    Follow Art, then Check.
11. **Alternating colors**, as designed.

## Decisions made here

- **An item of the project**, a timeline with privileges placed like
  footage, not an effect.
- **Three separate levels** of animation: inside, Contents, the clip.
- **The designer changes only the pattern**, never what uses it.
- **Clips brought in are copied**, separate from their originals.
- **Masking is set on the layer** and works in every timeline.
- **No seams by construction**, not by hiding them.
- **Cells that would leave gaps can't be entered**, rather than being
  warned about.
- **Tiles shaped by overhang**, exact in every layout, rather than by
  edges to edit in pairs.
- **One word for each idea**, as the [Glossary](#glossary) has them.
- **Snapping for the whole viewer**, not a private one.
- **Mirror Tile stays** as the quick look it is.

## Not in this plan

- Finding the nearest tile to any drawing.
- Tilings that never repeat (Penrose), and curved space (Circle Limit).
- Instances playing at different times, unless the colors' design takes
  it in: the footage has to be read at each delay, as Echo does.
- Exporting one period as a picture that repeats by itself.
