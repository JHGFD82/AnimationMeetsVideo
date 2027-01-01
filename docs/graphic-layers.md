# Images, shapes and text

Status: stills, shapes (rectangle, ellipse, polygon and star) and strokes
are **built** (steps 1, 2a and 2b, not yet tried in the running app), as
is text (step 3: Illustrator's character, paragraph and OpenType
settings, styled runs, kerning by hand and optical kerning, hyphenation,
variable axes, animators and text on a path, set in the inspector);
free paths (the Path effect, drawn and edited with the pen of
[pen-tool.md](pen-tool.md)) are **built** too, also not yet tried in
the running app, as are drawings imported from SVG files ([SVG
drawings](#svg-drawings)); so are handles in the viewer for shapes, a text block's
wrap width and a path's points (step 4), and gradients for the fills and
strokes of shapes, text and the Stroke effect (step 2c, see
[gradients.md](gradients.md)), and shapes combined into one outline
([shape-designer.md](shape-designer.md#combining)). Trim paths, text on a
path of its own, typing text in place and ink turned into a shape
([editing in the viewer](#editing-in-the-viewer)), and stills as effect
inputs are **planned** (see [Building it](#building-it)).
Pictures that don't come from footage:
still images imported from files, and shapes and text made in the app,
drawn as vectors.

## What they share

All three are visual clips like any other (see
[effects.md](effects.md#what-has-a-stack)): they have an effect stack, an
anchor point, transitions, Time and Shutter, and sit on video layers and
in nested timelines. Nothing about effects, keyframes or transitions is
special to them.

- **Source time** is the time since the clip's start, plus its trim start,
  as effects.md already says for stills. Keyframes count in it, so moving
  the clip moves its animation with it.
- **No end to run out of.** A still, shape or text clip can be trimmed as
  long as anyone wants, the way an adjustment clip can, at either end.
  Drawing its start out earlier than its source's start begins its
  source time again at the new start once the trim is let go (as After
  Effects moves a solid's start with its in point): everything kept in
  source time (keyframes, text styles, a Keyframing effect's span and
  base, the frame tied to the music) moves with it, so it all stays where
  it was on the timeline, and an expression's `source_time` counts from
  the new start. Speed changes nothing a still shows, but still changes
  how its keyframes play.
- **No sound.** They never have volume, pan or sound effects, and never
  go on Sound or Music layers.
- **Drawn by the compositor.** They have no composition track. The
  compositor gets their picture from the drawing tree instead of from
  `request.sourceFrame(byTrackID:)`.

## Stills

A still is an asset like a video or an audio file: imported into the
browser, kept by path, never modified, and replaceable.

- **Kinds.** `MediaKind.image`, `"Image"` in the project file. Anything
  ImageIO reads as an image: PNG, JPEG, HEIC, TIFF, GIF, WebP, PSD (flattened)
  and camera raw files, and [PDF pages](#pdf-and-illustrator-files). An
  [animated](#animated-pictures) GIF, PNG, WebP or HEICS is a video
  instead.
- **Import.** The browser's Import panel takes image files.
  `MediaImporter` asks ImageIO for the picture's size, orientation and
  color profile without decoding it. The asset's codec is the file's type
  ("PNG", "HEIC") and its color space is Rec. 709 unless the picture is
  HDR (a gain map or a PQ or HLG profile), when it is the matching HDR
  space, just as for footage.
- **Length.** The asset's duration is the length a still gets when placed
  from the browser: 5 seconds. Its clips can then be trimmed out to any
  length (`sourceDuration(for:)` is unbounded, as for adjustments), and a
  transition at a cut has as much of a still as it wants on either side.
  Not yet: like an adjustment clip, a still's leading edge can't be
  dragged earlier than its source time 0, where it started.
- **Orientation.** The EXIF orientation is applied when decoding, so the
  picture is upright as the person sees it in Finder.
- **Color.** The compositor works on encoded values without color
  management (see [rendering.md](rendering.md)), so a still is converted
  once, when it is decoded, into the encoding of the timeline it is drawn
  in: Rec. 709 for SDR, PQ or HLG for HDR. On an HDR timeline an HDR
  picture's gain map is applied, so it stays bright; on an SDR timeline
  the SDR rendition is used.
- **Size.** Decoded at most at twice the size that fits the timeline's
  frame, and never more than 8192 pixels on its long side. Scaling a still
  up past 200% softens it; a 50-megapixel photo on an HD timeline doesn't
  hold 400 MB of half floats.
- **Transparency** is kept, premultiplied, as footage's alpha is.
- **Fitting.** A still is fitted into the frame like footage: as large as
  fits, centered, its aspect kept.

### PDF and Illustrator files

A PDF comes in as a still, named "PDF" as its codec, drawn by Core
Graphics (`DocumentPages`) at the size a large picture would be kept at:
twice the size that fits the frame, however small the page says it is, so
it is as sharp in a 4K timeline as in an HD one. A page paints no paper, so
what is below shows where it has nothing. Its crop box is what is shown,
turned as the page says.

A clip shows the first page, or the one set as **Page** in its inspector,
which is there when the file has several (`TimelineClip.page`, `"page"` in
the project file). The browser and a clip's thumbnails show the first.

Most Illustrator files (`.ai`) hold a PDF and are read as one. Those saved
without it, and EPS and PostScript files, which macOS no longer reads, are
refused with what to save instead, and a PDF that needs a password with
that reason.

### Animated pictures

An animated GIF, PNG (`.apng` too, which macOS has no type for), WebP or
HEICS comes in as a video, and trims, retimes, previews and exports as
footage does. A file with one frame stays a still. How often the file says
to repeat is ignored.

- **Through a movie.** `AnimatedPicture` writes the frames once to a ProRes
  4444 movie in the package's `Cache/References/`, kept and deleted as a
  Matroska file's is ([matroska.md](matroska.md)), and `MediaFile` opens
  that in the file's place. Read in place, a GIF's last frame took 1.1 s at
  1080p after 119 others, since each is drawn over those before it. ProRes
  4444 was at most 2 of 255 off on flat color with hard edges, where HEVC,
  which keeps color at half the resolution, was off by up to all of a
  channel. HEVC with whole color was as good and much smaller, but not every
  Mac the app runs on is known to decode it as fast.
- **Timing.** Each frame lasts as long as the file says, in 1/60000 s,
  rounded from the whole sum so it never drifts; the movie's frames are as
  uneven as the file's. 10 ms or less is 100 ms, as in browsers. ImageIO's
  clamped delay isn't used: it makes every delay under 50 ms in an animated
  PNG 50 ms.
- **Partial frames** and how each is disposed of are put together by
  ImageIO; the tests hold such files made by hand.
- **Color** is converted to Rec. 709, as a still's is, and transparency
  kept.
- **Size.** A movie takes 0.2 to 0.7 bytes a pixel, so a file with more than
  3 billion in all its frames (about a minute of 1080p at 24 fps), or a side
  over 8192, is refused with the reason.
- **After Its End.** A clip can be any length: past the last frame, and
  before the first, it loops (the default), holds that frame or stops,
  showing nothing. It is in the effects panel's Time group and the clip's
  Speed menus. The clip's own source time has no end, as a still's hasn't,
  so trims, slips, speed, keyframes and transitions work on it as they do
  there; `SourceFold` says which moment of the file each is, and is asked by
  everything that reads the file. In the composition each round is a piece
  of its own (`Placement.Piece.folded`): an hour of a loop 0.2 s long, 18,000
  pieces, builds in under half a second in a debug build. Rounds shorter
  than a timeline frame are a piece a frame. The filmstrip marks each
  restart, and is empty after Stop. A trim past the start keeps where in the
  animation each frame is.
- **The last frame twice.** The movie shows its last frame again for 0.2 s
  after the animation's end (`AnimatedPicture.tail`), which no clip plays:
  an export's reader gave nothing for a single moment read late in a
  track's last sample, so a loop played backwards kept the frame before it,
  and one stopping there stalled.
- **Those already in a project** as stills, from before this, stay stills
  until **Reimport as Video**, in the menu of the file in the browser and of
  a clip of it. It changes the file in place, for all its clips, whose
  number it gives; they keep their places and lengths, and loop.

### How a still is drawn

`MediaDraw` gains a `still`: the decoded picture, held by a shared cache
(`StillImages`) keyed by the file, its stamp on disk, the timeline's color
space and the decoded size. It is decoded while the composition is built,
off the main actor, never while a frame is drawn. The next build finds it
without opening the file, whose size in pixels is remembered for each
version of it: opening a PNG decodes it all. A media draw with a
still has no track: `trackIDs` leaves it out, and `sourcePicture` returns
the still instead of reading a frame. Everything after that (the stack,
transitions, motion blur, trails) is the same code footage goes through.

- **Composition length.** A composition ends with its last track's media,
  so a timeline of stills alone would have no length and no video track
  for the player to draw. When nothing else gives it pictures there, a
  black frame movie written once to the app's caches folder (like the
  silence file `padSound` uses) is stretched under the stills. No
  instruction draws that track.
- **Never passthrough.** A still has no frames to pass through, so a
  stretch holding one still is drawn by the compositor even in export.
- **Render key.** A still is keyed by its file and stamp, not by a file
  time, so moving a still keeps its render.
- **Blend, echo and trails** of a still have no other frames to mix in:
  frame blending and echo leave it unchanged; trails still work, since they
  draw the finished clip at earlier moments and a moving still moves.
- **Missing file.** As for footage: the viewer leaves a gap, and export
  stops with the asset's name.

### Not analyzed

Stills have no scenes, beats, filmstrip or reference data. The browser
shows one thumbnail (ImageIO's `CGImageSourceCreateThumbnailAtIndex`), and
a timeline clip shows the same picture. Replacing a still takes another
image, which needs no alignment; replacing it with footage, or footage with
a still, is refused.

## Shapes

Shapes are **effects**: a Rectangle, Ellipse, Polygon or Star in a clip's stack draws
its shape over the picture handed down to it, and the steps below act on
both. That is the stack's own rule (see [effects.md](effects.md#the-idea-the-list-is-the-render-order)),
and it means keyframes, eases, the graph editor, presets, copy and paste,
and saving all work on shapes as they are.

- **Shape clips.** `ClipSource.graphic` is a clip with no picture of its
  own: it starts from transparency, so its picture is what its shapes
  draw. Like an adjustment clip it has no length to run out of. The
  shape button in the timeline's header makes one at the playhead (New
  at Playhead: Text, a shape, a Waveform or a Solid; see "Where a
  new one goes"), five seconds long, holding one shape sized to the frame,
  and opens it in its designer; so
  does the browser's Generators tab, and a shape added to a shape clip
  is sized the same way. It is drawn in its own tone.
- **Generators, not effects.** Shapes and text make clips of their own
  and go only into a shape or text clip's stack
  (`EditingProject.stack(of:takes:)`): adding one to footage is refused,
  and pasting effects or a preset onto footage leaves them out. The
  Effects Library doesn't list them; the browser's **Generators** tab
  does (see [browser.md](browser.md#tabs)). Dragged onto the video area,
  one makes a clip where it lands, on the layer under the pointer or a
  new one (`addGenerator`); dropped on footage it goes on a new layer
  just above; dropped on a shape or text clip, it joins its stack, below
  what is there, which is how text comes to follow a shape's path.
  Clicked, it makes a clip at the playhead. Made either way it opens in
  its designer, which is where these objects are made; a Solid has none.
  A lower third over footage is a shape layer above it.
- **Where a new one goes** (`EditingProject.addNewObject`). One made at
  the playhead, from the shape button, the Generators tab, an SVG file
  imported or drawn on the picture, goes on the current layer: that of
  the clip selected in the timeline, or the layer selected by its name.
  It lasts five seconds, or up to the next clip there, which doesn't move.
  A layer has no room for it with the playhead on a clip there, when it
  can't take one (an adjustment layer), or where its bar would be under
  50 points wide as the timeline is zoomed (`NewObjects`): then it goes
  on the next layer up with room, passing over those that are hidden,
  masked or only mask others, where it would be out of sight or cut.
  With none, or with nothing selected, it goes on a new layer at the top,
  at its whole length, and the timeline scrolls to that layer. In a
  pattern it always has a layer of its own.
- **The clip's drawing in the effects panel.** On a shape or text clip,
  the shapes and text it draws are the clip itself, not effects applied
  to it: the effects panel shows them first, pinned above its other rows,
  each titled with its kind's symbol and name ("Text", "Rectangle"). They
  have no drag handle or enable checkbox, and their ⋯ menu has only
  Reset and Add Control, so they can't be moved, turned off, copied,
  duplicated or deleted from there; Delete, Cut, Copy and Duplicate
  ignore them (Delete still removes a selected control of theirs).
  Further shapes in the same clip (a circle for text on a path) show the
  same way. Effects added to the clip (a Transform, a Stroke) are its
  stack, listed below the anchor point as on any clip. Which effects are
  the drawing is `TimelineClip.drawingEffects`: on a `.graphic` clip, the
  effects of its stack that draw a shape (`EffectKind.drawsShape`), in
  stack order; `stackEffects` are the rest. It is the one place that
  says where a clip's drawing is kept. The model still keeps the drawing
  in the stack, where it draws in stack order.
- **Solid.** One flat **Color**, with a **Size** that starts at the
  timeline's frame. It has no Position: Transform places it, and Size is
  apart from Transform's Scale, so a mask on it keeps its shape as Size
  changes. It keeps its size when the timeline's frame changes; **Fit to
  Frame**, in the inspector and in the menus of the effect and of its
  Size, makes it the frame's again. Its handles are the width, the height
  and the corner.
- **Controls.** Rectangle and Ellipse have a Size (width and height,
  which can be linked, but aren't at first); Polygon and Star have Points
  (a whole number, 3 to 100), Radius, Rotation and, for a star, Inner
  Radius, with the first point straight up. Rectangle, Polygon and Star
  have Corners: the radius each corner is rounded to, as round as fits in
  half of each edge beside it. A rectangle's Corners menu has **Squircle**:
  each corner a quarter superellipse (exponent 5) reaching 1.6 times the
  radius along each edge, easing into it the way app icons do; at its
  roundest the whole rectangle is one squircle. Saved as `squircle` on the
  control. All have Position (an offset of the
  shape's center from the frame's center), Fill and Stroke (colors with
  opacity, picked with a color well), Stroke Width, and the stroke's Edge,
  Join, Cap and Dash (see [Strokes](#strokes)). Turning Fill or Stroke off
  leaves it out. Colors are the timeline's encoded values, as a
  transition's dip color is.
- **Drawing.** Fills and strokes alike are areas filled with a color
  (`ShapeRendering`), in 32-bit floats, into a picture the size of their
  bounds in output pixels, kept within the canvas margin.
- **Staying sharp.** While only moves (Transform's Position, Scale and
  Rotation) follow a shape in the stack, they are applied to its outline,
  not to pixels, and it is drawn once, at the size it ends up, when a step
  needs pixels (Color, Blending, Matte) or the stack ends. A shape scaled
  to 800% is as sharp as one made that size. Opacity after a shape is
  applied as it is drawn. A nested timeline's moves are pushed into it,
  so its shapes stay as sharp, unless an effect inside depends on pixel
  size (a blur), which stops the push there (see
  [effects.md](effects.md)). Transitions still move the drawn picture.
- **Render key.** A shape's step is part of the key, so changing a shape
  re-renders it, and moving the clip doesn't.

### Strokes

In most tools a stroke is an attribute of a path, so it can't be stroked
again, and putting it outside a letter's edge means turning the text into
outlines first. Here a stroke is an area worked out from an outline, and
anything with an outline can be stroked, however often:

- **Edge.** Center straddles the outline. Inside and Outside are a
  centered stroke twice as wide, cut to that side of the outline with
  Core Graphics' path operations, so an inside stroke keeps the shape's
  size, an outside one never covers it, and their corners follow the
  outline's own.
- **Offset** moves the outline out by that many pixels before it is
  stroked, or in for a negative number, as a mask's Expand grows a path
  (the outline united with, or cut by, a band twice the offset wide,
  joined as the stroke joins). Edge then goes by the moved outline. Only
  a closed outline moves: an open path has no inside to move from, so
  its stroke ignores Offset. Text's strokes take it too.
- **Join** (Miter, Round, Bevel), **Cap** (Flat, Round, Square, for the
  ends of dashes) and **Dash** (dash and gap lengths in pixels; solid while
  the dash is 0, and a gap of 0 is as long as the dash).
- **The same controls everywhere.** A shape's stroke and the Stroke
  effect list the same ones (`EffectKind.strokeShapeControls`), and the
  inspector shows them the same way: the color, then Width, Edge, Offset,
  Join, Cap and Dash only while the color is on. A new Stroke effect
  starts 4 pixels wide, so it shows as soon as its color is turned on.
- **The Stroke effect** strokes the outline of everything the shapes above
  it in the stack drew, their strokes included, where they are by then.
  So a rectangle with a fill and a stroke, followed by a Stroke, has a
  stroke around its stroke; another Stroke goes around that one. Text
  (step 3) has the same outlines, so an outside stroke on text is one
  Stroke effect. A mask, Matte, key or Blending step, or a look that
  reads beside each pixel, changes what the shapes cover, so their
  outlines end there (`EffectKind.endsShapeOutlines`): a Stroke after a
  Chroma Key on a shape follows what the key left, not the shape.
- **With no shapes to follow** (on footage, or after one of those steps)
  the Stroke effect strokes the edge of what the picture covers: its
  alpha, as a Subject Mask, Path Mask, Matte or key cut it, or the
  footage's own (`AlphaStroke`). The ring is the alpha grown and shrunk
  round each pixel by the width (Core Image's morphology), on the side
  Edge says, after Offset grows or shrinks it; so its corners are round
  whatever the Join, and Cap and Dash do nothing. A gradient lies over
  the frame. On opaque footage with no cut, the edge is the frame's.
  The stroke is as opaque as the edge it is on: each pixel's alpha and
  the rings grown and shrunk from it are taken as nested shares of the
  pixel, and the stroke covers the share between its rings, over the
  picture where they overlap and beside it where they don't. Round an
  edge at half opacity the stroke is at half; across a feathered edge
  it is the hard stroke feathered as the edge is, so it ramps with it.

- **Free paths** (built). A Path effect: a closed flag and a list of
  vertices, each a point with an in and an out tangent, in pixels from
  the frame's center plus its Position, keyframed whole: between two
  keyframes with the same number of vertices each point and tangent
  blends; with different counts it holds until the next. An open path is
  stroked, never filled. Convert to Path in a primitive's ⋯ menu keeps
  its shape at the playhead. Drawn and edited with the pen; see
  [pen-tool.md](pen-tool.md).

Still to come:

- **Gradient fills** for fills and strokes alike: built for shapes, the
  rest planned; see [gradients.md](gradients.md).
- **Combining shapes**: built. A shape's **Combine** (Separate, Unite,
  Subtract, Intersect or Exclude) joins it to the shapes right behind it
  in one outline, live; see
  [shape-designer.md](shape-designer.md#combining).
- **Path operations** still planned: offset paths as shapes of their own
  (a stroke's Offset is built), and **trim paths** (start, end and offset
  in percent, for drawing a line on).

## SVG drawings

An SVG file comes in as a shape layer that draws the file's own paths
in its own colors: one **SVG** effect (`EffectKind.svg`) holding the
drawing (`VectorArt`), read once and kept in the project. The file
isn't kept, linked or watched; editing it later changes nothing, and
importing it again makes a new clip.

- **Where they come in.** Import… and a drop on the browser make a
  clip per file at the playhead of the open timeline, where any new
  object goes (the Import panel
  offered SVG before, through images, and ImageIO couldn't read it:
  F167). Dropped on the timeline, the first goes onto the layer under
  the pointer at the drop time, or a new layer when that layer can't
  take it, and the rest onto new layers. The shape button's New Shape
  Layer menu has **SVG…**, which opens a panel for them. A file that
  can't be read is named with the reason (not XML, not SVG, larger than
  32 MB, more than 20,000 shapes, or drawing nothing that shows); the
  others still come in. Each is five seconds, like a still.
- **Reading** (`SVGReader`). Paths (every command, arcs made into
  curves), rectangles with rounded corners, circles, ellipses, lines,
  polylines and polygons; groups, nested `<svg>`, `<use>` and
  `<symbol>` (a loop of them ends); every transform; style in
  attributes, in `style` and in `<style>` sheets of simple selectors
  (a tag, `.class`, `#id`, `tag.class`, `*`); fill and stroke colors
  (every CSS form and name), their opacities and a group's, the fill
  rule, stroke width, joins, caps, miter limit and dashes; `display` and
  `visibility`. Linear and radial gradients are kept as laid out
  (bounding-box or user units, `gradientTransform`, a focal point,
  `spreadMethod`, stops inherited through `href`). Clipping paths cut
  what they hold; a mask, by luminance or by alpha, cuts to its shapes
  and shows them as its paint says: one shade fades what it masks, one
  gradient becomes a gradient of its color. Reading is outlines, so
  what it draws ends up as `VectorArt.Item`s: a path, a fill or stroke
  color, and a gradient for either.
- **Left out**, and named in the inspector ("Not drawn: …"): text,
  embedded images and HTML, filters, blend modes, a mask whose shapes
  show by different amounts (drawn showing fully), clipping or masks in
  bounding-box units, and colors it didn't recognize (drawn black).
  Patterns are drawn black.
- **Controls.** Size and Position only, as an ellipse has (the drawing
  is stretched to Size); Size starts as large as fits the frame with
  the file's shape kept, linked. No Fill and Stroke group: its colors
  are its own. The viewer's handles are an ellipse's. It isn't listed
  among the Generators, and an SVG effect can't be added to a stack by
  hand.
- **Drawing.** Each fill and stroke is an area the compositor fills
  (`ShapeStep.paints`), a gradient's laid out in the frame's pixels
  (`VectorGradient.paint`), so an SVG stays as sharp as any shape at
  any size. Its render key holds a fingerprint of the drawing
  (`VectorArt.fingerprint`, FNV-1a, stable across launches) and its box.
- **Checked against AppKit.** `SVGCorpusProbe`
  (`SVG_CORPUS=<list file or folder>`) reads every file and draws it
  beside `NSImage`'s drawing of it. On 3,259 files found on a Mac, 3,225
  read (7 weren't XML, 27 draw nothing) in about 1 ms each, and 3,025
  are within one level of AppKit's at 96 pixels. Most of the rest are
  embedded images and Illustrator's hidden layers with visible children
  (hidden, as the standard says), or AppKit's own differences (a style
  sheet's `display:none` ignored, `mask-type:alpha` taken as luminance).

## Text

Text is a shape (`EffectKind.text`, in the Shapes category) whose
outline is a block of text, laid out with Core Text and drawn as glyph
paths through the same code as the other shapes (`ShapeStep`'s `.text`
outline), so it has a fill and a stroke, takes a Stroke below it, and
stays sharp through moves the same way. A text layer is a shape clip
holding one: Text from the timeline's New button or the browser's
Generators tab, clicked or dragged onto the timeline.

Built (step 3a):

- **Content.** `Effect.text` (`TextContent`) holds what isn't a control:
  the words and the font's PostScript name, one font for the whole block.
  Everything else is a control, keyframed like any other numbers are, in
  the groups of Illustrator's and InDesign's panels. Each applies to the
  whole block (`TextOutline.Setting`):
  - **Character.** Size (pixels; a new layer's is a ninth of the frame's
    height); Leading (baseline to baseline in pixels, 0 for Auto, 120% of
    the size); Kerning (Metrics, the font's pairs; Optical; or None); Tracking
    (thousandths of an em after each letter); Vertical and Horizontal
    Scale; Baseline Shift (up); Character Rotation (each letter about its
    middle, clockwise, as the app's other rotations turn); Case (Normal,
    All Caps, Small Caps, All Small Caps); Underline and Strikethrough.
  - **Paragraph.** Alignment (Align Left, Center or Right; Justify with
    the last line left, centered or right; Justify All Lines); Left, Right
    and First Line Indent (below 0 hangs the first line); Space Before and
    After, between paragraphs; Wrap Width (0 sets each paragraph on one
    line); Hyphenate; Anchor.
  - **OpenType.** Ligatures (Standard, None, or Standard and
    Discretionary); Contextual Alternates (on at first); Figures (Default,
    Tabular or Proportional, Lining or Oldstyle); Fractions; Ordinals;
    Swash; Stylistic Alternates; Stylistic Set (1 to 20, 0 for none).
  - And the shapes' Position, Fill and Stroke controls. The block's
    anchor (its middle at first) sits at the frame's middle plus Position.
- **Layout** (`TextLayout`). Each paragraph is wrapped with
  `CTTypesetterSuggestLineBreak` within the wrap width less its indents
  (allowing for horizontal scale), or set whole. Lines are stacked a
  leading apart, with paragraph spacing between paragraphs, and lined up
  within the block (as wide as the wrap width, or the widest line and its
  indents). Each glyph's outline comes from `CTFontCreatePathForGlyph`
  with its run's own font, so letters a font lacks fall back as Core Text
  picks, and is scaled, then turned about the middle of its advance, then
  shifted. Underline and strikethrough are rectangles added to the
  outline, as thick as the font's underline: the underline where the
  font puts it, the strikethrough half the x-height up. So they fill,
  stroke and stay sharp with the letters. A glyph with no outline (an
  emoji's picture) draws nothing. Laid-out blocks are kept by what was
  set, so layout is redone only when the words or styling change, not
  for every frame or move.
- **How Core Text is asked.** Tracking is `kCTTrackingAttributeName`,
  which leaves kerning pairs alone; Kerning None is a kern of 0 (the
  OpenType 'kern' feature turned off does nothing); All Caps draws the
  words uppercased. Small caps, ligatures, figures and the rest are
  OpenType features on the font (`kCTFontFeatureSettingsAttribute`), and
  Core Text keeps only those the font has, so a font without one draws as
  if it were off, as the inspector says. Small caps are the exception: a
  font without 'smcp' gets them made as Illustrator makes them, its
  lowercase letters drawn as capitals at 70% of the size (with All Small
  Caps, its capitals too); a font with it (Didot) draws its own.
- **The inspector** shows every shape and text of the selected clip, in
  stack order, laid out as Illustrator's and InDesign's panels are. A
  Text effect has a Text group (its words in a text editor), Character,
  Paragraph, Path and OpenType. Character has full-width Font and Style
  menus from `FontCatalog` (keeping the style's name when the family
  changes), the variable axes, then its numbers as fields with icons, two
  to a row (size and leading, kerning's method and tracking, vertical and
  horizontal scale, baseline shift and rotation), then Case as four
  buttons (Aa, AA, Aᴀ, ᴀᴀ) and Underline and Strikethrough as buttons
  that stay lit. Paragraph has the seven alignments as icon buttons, the
  indents, wrap width and spacing as fields two to a row, the anchor as
  the nine points of a box (Illustrator's reference point) and a
  Hyphenate checkbox. OpenType has Ligatures as three buttons, Figures
  as spacing (Auto, Tabular, Proportional) and style (Lining, Oldstyle)
  buttons, contextual alternates, swash, stylistic alternates, ordinals
  and fractions as buttons that stay lit, and the stylistic set. Another
  shape has a group of its own controls (`ShapeInspectorGroup`: a
  rectangle's size, corners and position, a star's points and radii),
  and a Stroke effect one of its stroke. Each drawn shape and text then
  has **Fill & Stroke** (`PaintInspectorGroup`): Fill and Stroke, each
  with a checkbox that leaves it out, a color well and its opacity, and
  while there is a stroke its width, Edge, Join and Cap (icon buttons
  drawn like the stroke they pick, as in Illustrator's Stroke panel) and
  Dash. With more than one shape, each group is titled with its effect's
  name. Every control is an `InspectorControlRow` (a name and fields, or
  in a grid a field with its icon); the shared buttons, fields and point
  grid are the design system's (`PanelSegmentButton`, `PanelField`,
  `PanelPointGrid` and the rest, in `PanelControls.swift`). Leading reads
  "Auto" at 0, a size has its link.
  - **In a narrow panel** a control without room beside its name goes
    under it, the row's whole width (`InspectorRowLayout`): two numbers,
    the four paint types, a number with its keyframe buttons. A
    gradient's stops always have the whole width. The panel is 280 points
    at its narrowest, where every group fits (`InspectorWidthTests`).
  - **No keyframing.** The inspector sets values outright; keyframes are
    the effects panel's. A control (or variable axis) animated there
    shows its value at the playhead read-only, dimmed, with an amber
    keyframe badge whose help says to change it in the Effects panel,
    rather than an edit quietly adding a keyframe. The selected
    letters' rows (styled runs, below) follow the same rule. One
    exception keeps the stopwatch and keyframe buttons: a **Text
    Animator**'s controls, since it exists only to animate.
  The effects panel shows the ones that can be keyframed, its numbers
  and colors, under headers
  (Character, with the font's variation axes after its controls;
  Paragraph, with Position; Path; OpenType; Fill & Stroke; then a
  **Letters “…”** header for each styled run, below), and leaves
  the choices (font and style, Kerning, Case, Alignment, Anchor, On
  Path, Flip, the OpenType on-or-offs, Edge, Join, Cap) to the
  inspector; a Text effect with no words says so there. Reset keeps the
  words and font.
- **Styled runs.** `TextContent.runs` set some letters apart from the
  block: each a range of UTF-16 code units (as the text editor counts)
  and a `TextStyle` of optional settings: font, size, leading, kerning by
  hand, tracking, baseline shift, vertical and horizontal scale,
  character rotation, an X and Y offset, case, underline, strikethrough,
  and fill and stroke colors. The words are typed in an AppKit text view
  (`TextWordsEditor`), since SwiftUI's editor doesn't say what is
  selected. With letters selected, the inspector's Character group sets
  theirs (`TextSelectionRows`): each row shows the first selected
  letter's own setting, or the block's dimmer, a button gives the
  block's back, and Clear Styling gives back all of them. Only the
  kerning method (Metrics, Optical, None) stays the block's. Kerning
  set on a selection goes after each selected letter but the last
  (`TextContent.kerningRange`), so it opens or closes the pairs inside
  it; with one letter selected, the pair it begins. A line is spaced by
  the largest leading of its letters (Auto, 0, being 120% of a letter's
  size), as in Illustrator. Character rotation turns each of the run's
  letters alone. Offset X and Y move the letters right and down from
  where they are set, after the block is laid out, so the other letters
  and the block's size stay put; on a path they move along it and away
  from it. Typing keeps runs on
  their letters: what is typed takes the style of the letter before it,
  and an edit the editor makes itself (an undo) keeps the styles of what
  is unchanged at either end. Adjacent letters styled alike are one run.
  - **Keyframes.** A run's numbers (size, leading, tracking, baseline
    shift, scales, kerning by hand, rotation, offsets, stroke width) and colors are values that can
    be keyframed in the clip's source time (`TextRunStyle`). The
    inspector gives letters their own of a setting; the effects panel
    keyframes it: after the text's other sections, each run with a
    setting of its own has a header of its letters ("Letters “Hello”",
    `TextContent.quotedLetters`) and a row for each such setting
    (`TextRunSetting`, `EffectsPanel.runRow`) with its stopwatch,
    keyframe buttons, lane and graph editor
    (`AnimatedParameter.textRun`, which names the run by the code unit
    it starts at). Its ⋯ menu gives the letters the block's setting back,
    which takes the row away. Editing a run's keyframes there
    (`TextContent.changeRun`) keeps it a run of its own even if it comes
    to match a neighbour, so its row stays put. Runs and font axes
    are values to the viewer, as controls are (`Effect.bare` leaves
    them out of `StructureKey`), so a drag of one is held and drawn
    as it goes, not rebuilt each step. The words and font are left
    out of `StructureKey` too, so typing or picking a font is drawn
    at once without building the player again; `structure` keeps
    them, since they name the clip. The letters' color wells hold
    their drags as the block's do (`HeldColorWell`). Its font,
    case, position, underline and strikethrough are choices and hold
    still. They combine with the block's by replacing: a setting a run
    has replaces the block's for its letters, its own keyframes with it,
    so the block's keyframes don't reach those letters; a setting it
    lacks follows the block's keyframes. Setting one starts from the
    block's value at the playhead. The layout gets each run's values at
    its moment (`TextStyleRun`). Run keyframes count as animation for
    the render cache, F9's eases reach them, and they are saved as a
    control's are (`{"value": …}` or `{"keyframes": […]}`).
  - **Colors.** A run's own fill or stroke color paints its letters
    whether or not the block's fill or stroke is on, and letters without
    one take the block's, or nothing while it is off. A run's stroke is
    drawn as the block strokes (its Edge, Join, Cap and Dash, kept even
    while the block's stroke is off: `ShapeStroke(geometryOf:)`), at the
    run's own Stroke Width or the block's; giving letters a stroke color
    while their width is 0 gives them a width, a thirtieth of the size,
    so the color shows. The letters are drawn as pieces, one per style,
    all the fills first and then the strokes, so a stroke may overlap a
    neighbouring letter's fill as in Illustrator.
  - **Layout.** Each letter's scale is its font's matrix, so Core Text
    measures, wraps and draws it scaled; a run's positions come back
    without that scale, so each run is scaled and set where the runs
    before it end (`CTRunGetTextMatrix`). Auto leading is 120% of the
    largest size in each line, and a line is as tall as its tallest font.
    Letters whose styles differ only in color, tracking, rules or kerning
    share one font, so Core Text still kerns pairs across them.
- **Kerning by hand.** With the cursor between two letters, Character
  has a Kern row for that pair, in thousandths of an em, saved as the
  first letter's run's `kerning`. It moves every later letter of the line
  along, after the font's own pair kerning and the tracking, and widens
  the line for alignment. It is added after Core Text sets the line,
  since Core Text's tracking puts half its space before a letter, so a
  line wraps as if it weren't there and may reach past the wrap width by
  that much.
- **Superscript and subscript** are a run's Position. A font with the
  OpenType 'sups' or 'subs' feature draws its own (checked with
  `FontCatalog.supports`, which asks Core Text for the feature and sees
  whether it keeps it); otherwise they are made as Illustrator makes
  them, at 58.3% of the size, raised or lowered by a third of it.
- **Hyphenation** is a Paragraph setting, off at first. Core Text's line
  breaking doesn't hyphenate, so where it breaks a wrapped line before a
  word that would partly fit, or inside a word too long for a line, the
  latest place the word can be hyphenated
  (`CFStringGetHyphenationLocationBeforeIndex`, in the Mac's language
  where it hyphenates, else English) whose part and a hyphen fit the
  line is taken, and the hyphen drawn in the last letter's style. Words
  shorter than four letters aren't broken.
- **Optical kerning** is Kerning's third choice. Core Text has none, so
  `OpticalKerning` approximates it from the letters' shapes: each glyph is
  rasterized once (cached by font, size and glyph) into 48 horizontal
  bands across the font's height, giving how far in its ink starts from
  either side. A pair's space is the mean over the bands of the gap
  between the first's right ink and the second's left, a band where
  either has no ink counting as a quarter em (so an open side doesn't
  read as a gulf), and each pair moves so its space matches a reference
  pair's, "HH" between capitals and "nn" otherwise, by at most 0.15 em.
  It starts from plain advances (the font's pairs off) and goes through
  the same per-letter offsets as kerning by hand, which add to it. Tested
  against Helvetica Neue's designed pairs, it closes "AV", "To", "Ty" and
  "LT" by between half and twice as much as the designer did, and leaves
  "HH" and "nn" as they are; it is a heuristic, not Adobe's algorithm.
- **Variable fonts.** A variable font's axes (`FontCatalog.axes`, from
  `CTFontCopyVariationAxes`, hidden axes left out) each get a field
  under Style in Character, keyframed in the effects panel like the
  controls, so a word can animate from light to black. They aren't controls, since a
  font's axes aren't known until it is picked: `TextContent.variations`
  keeps each by its four-letter tag with its `AnimatedValue`, saved as
  `"variations": [{"axis": "wght", "value": …}]`. They last through a
  change of font, and a font without an axis ignores it. They apply to
  every letter, a run's font too (`kCTFontVariationAttribute`). Their
  keyframes behave as a control's: each axis is a parameter
  (`AnimatedParameter.textVariation`, by tag), so it has a row under the
  Text effect's Character header in the effects panel, after its
  controls and apart from the font's named styles (which are presets of
  the axes, picked in the inspector and never keyframed), with its lane of
  keyframes (moved, deleted and eased there) and its graph editor; F9's
  eases reach it; and its keyframes count as animation for the render
  cache. Resetting it gives the font's default.
- **Animators.** A Text Animator effect (`"textAnimator"`, in Shapes)
  animates the Text effect directly above it, other Text Animators
  between, as After Effects' animators with a range selector do; with no
  Text effect there, the effects panel says so. Keyframing effects between
  them, which the panel doesn't list, don't count. Its controls, keyframed
  like any other: **Start**, **End** and **Offset** (percent of the units),
  **Based On** (Characters, Characters Excluding Spaces, Words, Lines),
  **Shape** (Square, which selects a unit the range's edge crosses
  partly; Ramp Up, wholly after the range; Ramp Down, wholly before it;
  Triangle, Round, Smooth), and what it does to each glyph in proportion
  to how much it is selected: **Position** (pixels), **Scale** and
  **Rotation** about the middle of the glyph's baseline, **Opacity**,
  **Fill** and **Stroke** (off at first; on, the glyphs' fill or stroke
  color mixes toward it, where they have one), and
  **Tracking** (thousandths of an em after each, the line kept to its
  alignment). Several apply in order. They work on the glyphs as laid out
  (`TextOutline.Animator`, applied in `pieces`), so animating them never
  lays the block out again; glyphs drawn alike are still one piece.
  Underlines and strikethroughs are drawn as a piece under each glyph,
  reaching to the next so they join, and placed with it, so they move,
  scale, turn and fade with the letters they are under (and follow a
  path); Character Rotation alone leaves them level, as in Illustrator.
- **Behaviors.** A Text Behavior effect (`"textBehavior"`, in Shapes;
  `TextBehavior`) spreads a turn, a move, a size and an opacity across the
  letters of the Text effect above it, as Motion's behaviors do, with no
  keyframes needed. It is worked on most easily in the
  [Text Designer](text-designer.md). It is
  matched to its text as a Text Animator is, and the two can be mixed,
  applying in order. **Based On**, **Start** and **End** say which units;
  the range's first is at **First Rotation** and its last at **Last
  Rotation** (a fan from -30° to 30° at first), and **Pattern** says what
  the ones between do:
  - *Ramp*: evenly from First to Last; with more **Passes** than one,
    starting over each time.
  - *Ping-Pong*: evenly there and back. *Oscillate*: the same, easing
    into each turn. An odd number of passes ends at Last, an even one
    back at First.
  - *Random*: each unit anywhere between, by its **Seed**.

  **First Pivot** and **Last Pivot** are the points the first and last
  letters turn about, in percent of the letter as drawn from its top left:
  0, 0 is its upper left corner, 50, 50 its middle (as both start), 100,
  100 its lower right, and past those is outside it. The letters between
  go evenly from one to the other whatever the pattern, so each keeps its
  own as the pattern moves. Letters are scaled about them too. They move with a letter an animator above has
  moved. (Called a pivot since a clip has an Anchor Point and text an
  Anchor.)

  **Speed** moves the pattern toward the last letter, in passes a second
  of the clip's source time (negative goes back); the ends then leave
  First and Last. For Random it is how many new sets a second, **Change**
  saying whether letters jump to them or turn smoothly; set to the frame
  rate, every frame has its own. **Offset** slides the pattern by hand, in
  the same units. Keyframe Offset rather than Speed: a speed is multiplied
  by all the time played, so one that changes makes the pattern skip.

  **First** and **Last Position** (pixels right and down), **Scale** and
  **Opacity** go from one to the other by the same pattern, and leave the
  letters alone at first.
- **Text on a path.** With **On Path** (the inspector's Path group) a
  Text effect follows the outline of the last shape drawn above it in the
  stack (a Rectangle, Ellipse, Polygon or Star, not other text), from
  **Path Offset** pixels along it, which can be animated to run the words
  round. The outline's first subpath is flattened (`TextPath`, curves cut
  into 24 pieces) in the frame's pixels. A closed outline is turned to
  start at its topmost point and run clockwise on screen, whatever way
  Core Graphics drew it (an ellipse from its right, counter-clockwise),
  so text sits outside the shape and reads clockwise from its top, as in
  Illustrator. Each glyph's baseline middle goes at its distance along
  the path, turned to the path's direction there, standing on its
  outside; later lines run parallel to it. **Flip** runs the text the
  other way from the same start, on the other side: inside a shape.
  Left-aligned text starts at the offset; centered text centers on the
  path's length, right-aligned ends at its end. A closed path goes round
  again; past an open one's ends the letters run on straight. Animators
  still apply, along the path. Position and Anchor don't place text on a
  path; underlines and strikethroughs follow it in pieces, one under each
  glyph.
  - **After moves.** A Transform between the shape and the text moves the
    shape, and the text follows it where it went: the compositor keeps
    the outline of the last shape it drew, moves it with every move after
    it as it does the shapes it hasn't drawn yet, and maps it back into
    the frame's pixels where the text is drawn
    (`ShapeRendering.following`), as the Stroke effect follows the edges
    above it. Only the outline moves: a Transform that scales the shape
    up makes the path longer, not the letters bigger. Stack folding still
    gives the text the outline as drawn, for its render key and wherever
    no compositor draws it.
  - **Its own path.** Text can't have a path of its own yet, so it
    follows a shape's, a Path's included.
- **Anchor** is a Paragraph choice of nine points (Top Left to Bottom
  Right, Middle at first): which point of the block, as wide as its wrap
  width or widest line and as tall as its lines, sits at the frame's
  middle plus Position.
- **Naming.** A shape clip with a Text effect is named by the first line
  of its words on the timeline, in the inspector and in undo steps
  (`resolvedInfo(for:)` of the clip), and VoiceOver calls it a text clip.
- **Missing fonts.** The project stores the font's name, not its file.
  Without the font, Core Text draws with a substitute, the name is kept
  and saved, and the inspector says which font is missing and what draws
  in its place. As with missing media, the viewer draws (with the
  substitute) and export, and background renders, stop with the font's
  name (`CompositionError.missingFont`), so a substitute is never written
  out: `missingFonts(in:)` finds every font a Text effect that is on uses,
  its own and its runs', in the timeline and those nested in it.
- **Render key.** The words, font and every setting are part of the
  shape's key, so changing any of them re-renders and moving the clip
  doesn't.

Still to come:

- **Editing in the viewer.** Typing in place. The wrap width has a
  handle (see [Editing in the viewer](#editing-in-the-viewer)).

## Editing in the viewer

Partly built: a primitive's and a text block's handles are, and a
Path's points and tangents (`PathHandles`, see
[pen-tool.md](pen-tool.md#editing-a-path)); selecting a clip by
clicking it in the viewer isn't. With nothing selected in the effects panel a
graphic clip gets the Transform handles, whose box is the rectangle
round what its shapes draw. With a shape or text effect selected, it
gets that effect's own handles instead (`ShapeHandles`, a handle set of
the viewer canvas of [viewer-handles.md](viewer-handles.md)), with the
shape's outline drawn dashed:

| Shape | Handles |
| --- | --- |
| Rectangle, Ellipse | Position at the middle; Size's width at the right edge, height at the bottom, both at the bottom right corner (Shift keeps the proportion; a linked Size keeps it from an edge too); a rectangle's Corners along its top edge, from the top left, no rounder than half the shorter side |
| Polygon, Star | Position; Radius and Rotation at the first point, turned as it is dragged round (Shift keeps the turn); a star's Inner Radius at its first notch |
| Text | Position; Wrap Width at the block's right edge, or its left while its anchor is on the right, the anchored side staying put. A block on a path has none. |

They work in the effect's coordinates at its place in the stack, mapped
through the Transform effects below it, so they stay on the shape. Each
edit is one undo step and sets a keyframe at the playhead where the
value is animated. Following [accessibility.md](accessibility.md), each
is an adjustable VoiceOver element, and Tab and the arrow keys pick and
nudge them (ten with Shift, a tenth with Option). The pen tool, which
draws shapes rather than ink over the picture where the external
display's markup once was, is in [pen-tool.md](pen-tool.md).

## Saving

- A still is an asset with `kind: "Image"`, written like any other.
- A shape clip is `source: {"kind": "graphic"}`. Its shapes are effects
  (`"rectangle"`, `"ellipse"`, `"polygon"`, `"star"`, `"stroke"`) written
  like any other, their controls as numbers (colors as `[r, g, b, a]`)
  or, for Edge, Join and Cap, the option's name. A size's link is written only when
  it differs from a new control's. A Text effect (`"text"`) also has
  `"text": {"string": …, "font": <PostScript name>}`; its Alignment is
  saved as the option's name like the other choices. A Path (`"path"`)
  writes its Path control's value as an array of vertices
  (`[x, y, inX, inY, outX, outY]`), so it can be read and edited by
  hand, and `"closed": true` while it is closed. An SVG (`"svg"`) has
  `"vector": {"name", "width", "height", "items": [{"d": <path data of
  M, L, C and Z>, "fill"?, "evenOdd"?, "stroke"?, "fillGradient"?,
  "strokeGradient"?}], "leftOut"?}`, the drawing on its own canvas.
  Loading stays strict.
- These are additions, so the format version stays the same: files
  without them read as before, and an older version of the app reports a
  file with them as invalid (strict loading names the unknown kind)
  rather than misreading it.

## Building it

1. **Stills** (done). `MediaKind.image`, import through ImageIO, the
   still cache (`StillImages`) and color conversion, `MediaDraw.still`,
   spare frames under transitions at cuts, the black frame for
   compositions without footage (`BlankFrame`), the render key, thumbnails
   in the browser and on timeline clips, skipping analysis, the project
   file, and replacement. `StillTests` draws a still alone and over
   footage, checks transparency, orientation, trimming past the placed
   length, the render key after a move, missing files, saving (offline
   too) and replacement. Not yet: no UI snapshot (thumbnails load
   asynchronously), and HDR stills are untested.
2. **Shapes.** (a, done) `ClipSource.graphic`, the Rectangle and Ellipse
   effects with fill and stroke, keeping shapes as outlines through moves,
   the New Shape Layer menu, color wells in the effects panel, and saving.
   `ShapeTests` draws shapes alone, over footage and in footage's own
   stack, checks an ellipse against its bounds, translucency, a stroke
   alone, sharpness at 800% (an edge that rasterizing first would blur
   across eight pixels), render keys, and saving; the `UISnapshots`
   case `shapeEffectsPanel` shows the controls. (b, done) Polygon and
   Star with rounded corners, stroke Edge, Join, Cap and Dash, and the
   Stroke effect; `ShapeTests` checks inside and outside strokes, a
   stroke around a stroke, a star's notches against a pentagon, dashes,
   and saving the choices. Choice controls now list their own options,
   which also fixes Matte's Take listing blend modes. (c, shapes done)
   Gradients, in [gradients.md](gradients.md).
   (d, done) Free paths and their keyframes ([pen-tool.md](pen-tool.md)).
   (e, combining done) Path operations
   ([shape-designer.md](shape-designer.md#combining)) and trim paths.
3. **Text.** (a, done) The Text effect, `TextContent`, Core Text layout
   and glyph paths (`TextLayout`) with the Character, Paragraph and
   OpenType settings, the inspector's groups for text and for every
   shape's settings, fill and stroke, `FontCatalog`, missing fonts in the
   inspector, naming clips by their text, and saving. `TextTests` checks
   centering, leading, paragraph spacing, wrapping, alignment against the
   wrap width, each justification, indents and a hung first line,
   tracking, kerning off, scale, baseline shift, character rotation, All
   Caps, underline and strikethrough, the OpenType features asked for and
   kept, reading the controls, empty text, a missing font, the font
   catalog, a text layer drawn over black, render keys, saving, naming,
   Reset and the empty-text note; the `UISnapshots` cases `textInspector`
   and `shapeInspector` show the inspector, and `inspectorSoundRows` its
   read-only animated values. (b, done) Styled runs: the
   text editor, selection rows, runs kept through edits, drawing and
   saving; `TextTests` checks editing, joining runs, a run's size, shift,
   scale, case, colors and underline, and saving, and `UISnapshots`'
   `textSelectionInspector` shows the selection's rows. Then, done: kerning
   by hand, superscript and subscript, hyphenation, optical kerning, made
   small caps, the anchor, and (c) variable axes, each tested in
   `TextTests` (`textPairKerningInspector` and
   `textVariableFontInspector` show their rows). (f, done) Missing fonts
   stop export. (d, done) Animators: `TextTests` checks each range
   shape, moving, fading and recoloring a range, scale and rotation about
   the baseline, tracking kept centered, ranges by words and lines, an
   animator drawn and saved, and its note with no text above;
   `textAnimatorInspector` shows its controls. (e, done) Text on a path:
   `TextTests` checks measuring and walking paths, following one from
   its offset, turning with it, centering on it, and following the shape
   above in a stack; `textOnPathDrawing` draws words round a circle with
   an animator.
4. **Viewer handles.** (a, done) Handles for primitives and a text
   block's wrap width, with their keyboard paths; `ShapeHandlesTests`
   checks each, through a Transform below, with a linked Size, and the
   keyframe rule. (b, done) Vertices and tangents, with free paths
   (`PathHandlesTests`). Selecting a
   clip by clicking it in the viewer is left out
   ([viewer-handles.md](viewer-handles.md#not-in-this-plan)).
5. **Stills as effect inputs**, so a PNG can be a Matte's input.
6. **SVG import** (done). `SVGReader`, `VectorArt`, the SVG effect,
   the three ways in, and saving. `SVGReaderTests` checks the canvas,
   path data, inherited style, style sheets and `<use>`, what is named
   as left out, gradients, clips and masks, refusals, saving and
   fitting; `SVGDrawingTests` draws colors, a hole, a stroke, a gradient
   and a mask, checks sharpness at 400% and the render key.

## Not in this plan

- Editing an SVG's paths or colors in the app, and importing PDF
  artwork as paths.
- 3D text or extrusion, planned in
  [3d-scenes.md](3d-scenes.md#solid-objects).
