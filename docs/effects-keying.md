# Keying & Masks

Status: **built**. Eleven effects in the Keying & Masks category of the
effects library (`"category": "keying"`), each an effect package that
ships with the app in `Sources/AnimationMeetsVideo/Resources/Effects/`
(see [effect-packages.md](effect-packages.md)). They cut the picture by
its color, its brightness, a clean plate or a shape, and tidy the alpha
they leave. They take their places in the library from
`BuiltInEffects.libraryOrder`, after the Matte effect, which cuts a clip
by a dropped picture and stays in Swift (see [effects.md](effects.md)).
A twelfth, Path Mask, is Swift too: it cuts the picture to a path
drawn with the pen, which a package's kernel can't take (see
[pen-tool.md](pen-tool.md)); and a thirteenth, Subject Mask, cuts it to the
drawn character in its footage, found frame by frame in the background
(see [subject-mask.md](subject-mask.md)).

Each leaves the picture's color as it is and changes its alpha
(premultiplied, as the compositor keeps it), so the layers below show
through what it clears. Each has Amount, and at 0% does nothing; between,
it mixes its alpha in.

## The effects

| Effect | Kernel | What it does |
| --- | --- | --- |
| Chroma Key | color | Clears a key color. Controls: Key Color, Tolerance, Softness, Spill Suppression, Invert, View (Result or Matte). |
| Luma Key | color | Clears the darks or the brights. Controls: Key Out (Darks or Brights), Threshold, Softness, Invert, View. |
| Difference Key | general, input | Clears what matches a clean plate dropped onto it. Controls: Tolerance, Softness, Invert, View. |
| Despill | color | Takes a key color's cast out of what is kept. Controls: Spill Color, Range. |
| Matte Choker | general | Shrinks or grows the alpha's edge and feathers it. Controls: Shrink/Grow, Feather. |
| Box Mask | color | Keeps inside (or outside) a rectangle. Controls: Center, Anchor, Size, Roundness, Feather, Angle, Keep. |
| Ellipse Mask | color | Keeps inside (or outside) an ellipse. Controls: Center, Anchor, Size, Feather, Angle, Keep. |
| Corner Mask | color | Keeps inside (or outside) four corners, a garbage matte. Controls: Top Left, Top Right, Bottom Right, Bottom Left, Feather, Keep. |
| Path Mask | Swift | Keeps inside (or outside) a closed path drawn with the pen. Controls: Path, Position, Scale, Rotation, Feather, Expand, Keep, Amount. Adding it picks the pen. |
| Subject Mask | Swift | Keeps the subject (or the rest) of the clip's footage, or on an adjustment clip of the top footage it reaches; cuts nothing until its mattes are made. Clicks in the viewer fix it. Controls: View (Result, Matte, Matte Over Picture), Follows (on an adjustment clip, which footage reached: Top, Second, Third, Bottom), Fix Point, Path (adds to the subject), Snap to Ink, Feather, Expand, Keep. |
| Gradient Mask | color | Fades the picture out from Start to End, linearly or as a circle. Controls: Shape, Start, End, Keep. |
| Alpha Tools | color | Invert Alpha, Alpha from Luma, Make Opaque, Premultiply, Unpremultiply, Show Alpha. |
| Restore Lines | general, 3 passes | Draws the outlines a key, matte or mask cut into again, over the effects after it. Controls: Thicken, Smoothing, Sensitivity, Widest Line, Line Color, Affected Only, Clean Edges, View (Result or Lines Only), and Against. |

A typical green screen stack, top to bottom: Corner Mask (Keep
Inside, around the subject, to cut away rigs and the screen's edges),
Chroma Key, Matte Choker (a pixel or two in, feathered), and Despill
if Chroma Key's own Spill Suppression isn't enough.

## How they work

### Keys

Keys work on the tone scale the looks share (`toTones`, black 0 and
reference white 1, the same in Rec. 709, PQ and HLG), so their settings
mean the same in every timeline color space. Color controls are Rec. 709
values, turned into the timeline's space by the kernel.

- **Chroma Key** splits each pixel's tones into brightness and chroma
  (the `luma` weights, Cb and Cr). How far a pixel's chroma is from the
  key color's, as a share of how strong the key color's chroma is, is
  compared with Tolerance: within it the pixel is clear, past Tolerance +
  Softness opaque, smoothly between. Comparing chroma alone means the
  screen in shadow keys out as well as in light, and grays and white are
  never keyed. Spill Suppression removes the part of each kept pixel's
  chroma that points toward the key color, with its brightness
  unchanged. The defaults (a screen green, 35%, 15%, 50%) clear typical
  green screens and keep skin, blue and white.
- **Luma Key** compares each pixel's brightness with Threshold, softened
  over Softness on the side it keeps.
- **Difference Key** reads the picture dropped onto it as its input (a
  frame of the same shot without the subject) and compares the two
  pixel by pixel: the distance between their tones within Tolerance is
  cleared. Where the plate has nothing, the picture is kept. Without a
  plate it does nothing, and the effects panel says to drop one.
- **Despill** removes chroma toward its color as Chroma Key's
  Spill Suppression does, for footage keyed some other way (with Matte,
  or a key below). Range narrows which hues count: at 100% every color
  leaning toward the spill color, lower only those closer to its hue.
- **Invert** on each key swaps what it clears and what it keeps, partly
  clear pixels too, before Amount mixes it in: Chroma Key keeps only the
  key color, Difference Key only what matches the plate (so where the
  plate has nothing, the picture is cleared; without a plate it still
  does nothing). Inverted, Chroma Key leaves Spill Suppression out, which
  would gray the color it now keeps. What was already clear above the key
  stays clear. The masks' Keep and the Matte's inverted modes do the same
  for them.
- **View: Matte** on each key shows its alpha as an opaque gray, the
  gray whose Rec. 709 value is the alpha (white opaque, reference white
  in HDR), for judging the key. Alpha Tools' Show Alpha does the same
  for any picture.

### Matte Choker

A general kernel reading a disk around each pixel, as far as the edge
can move: Shrink/Grow's size plus half the Feather. It averages the
alpha over 128 samples spread over the disk (a Vogel spiral). For a
straight edge the share of the disk that is opaque gives exactly how
far the pixel is from the edge, so the edge is moved by Shrink/Grow and
softened across Feather, centered on where it ends up. Corners round off
within the disk and details thinner than it thin out, as with any
choker. Where the edge grows, the color is the average of the opaque
pixels nearby. With both controls at 0 the picture is left as it is.
Its edges repeat past the picture's, so a subject touching the frame's
edge stays there.

### Masks

Each mask is a color kernel computing the signed distance from each
output pixel to its shape (rounded box, ellipse, four-sided polygon),
and softening across Feather, centered on the edge, at least one pixel
so the edge is smooth. Sizes and positions are in the timeline's pixels,
scaled to the output, so a mask looks the same at any viewer size.
Center and the corners are point controls: an offset from the middle of
the frame, down positive. Angle turns the shape clockwise. Keep Outside
inverts the mask. The link button between a Box or Ellipse Mask's width and
height keeps their proportion as either changes, as Transform's Scale has;
it is off to begin with, as a shape's Size is.

Box Mask and Ellipse Mask have an **Anchor**, the point of the shape
that Size and Angle work about, keyframes' in between included. It is in
percent of the way from the middle to the edges, along the shape's own
axes, right and down: 0, 0 is the middle, 100, 0 the middle of the right
edge, −100, −100 the top left corner, and past 100 it is outside. In
percent, it stays on its spot as the size changes, so a Box Mask
anchored on its left edge wipes to the right as its width grows. Center
is where the anchor is in the frame: the shape's middle until the anchor
is moved. In the viewer the crosshair moves the anchor and leaves the
mask where it is, changing Center to match, and a drag inside the mask
moves both ([viewer-handles.md](viewer-handles.md#an-effects-own-handles)).
Typing an Anchor changes it alone, so the mask moves to put that spot at
Center. A mask saved before there was an anchor draws as it did, and
gets the control when its crosshair is first dragged, or from the
effect's menu of controls.

The ellipse's distance is estimated from its gradient, so its feather is
even all the way round. The Corner Mask's corners can make any
four-sided shape; one that crosses itself keeps the two triangles it
makes.

Path Mask isn't a kernel: the compositor fills its path white with Core
Graphics at the size it ends up, grown or shrunk by Expand with path
operations, blurs it across Feather (a Gaussian of a quarter of it, so
the ramp is centered on the edge) and cuts the picture with it as the
Matte does. Its path is in the frame's pixels at its place in the
stack, so a Transform below it moves it with the picture. Open, or with
fewer than two points, it cuts nothing.

Gradient Mask is opaque at Start and clear at End, linearly between:
along the line from Start to End (Linear), or out from Start in a
circle reaching End (Radial). Keep End reverses it. Animating End across
the frame makes a soft wipe.

### Alpha Tools

- **Invert Alpha**: clear where opaque and the other way round, color
  kept (what was clear becomes black).
- **Alpha from Luma**: as opaque as the pixel is bright on the tone
  scale, so white titles on black become titles on nothing.
- **Make Opaque**: alpha 1, what was clear black.
- **Premultiply**: color multiplied by alpha again, for footage stored
  with straight alpha but read as premultiplied (a bright fringe at its
  soft edges).
- **Unpremultiply**: color divided by alpha again, for footage
  premultiplied twice (a dark fringe).
- **Show Alpha**: as the keys' View Matte.

### Restore Lines

A key with a hard edge eats into the soft sides of a drawn line, and an
effect that fills what it kept with flat color (Halftone) leaves the
line thin and jagged. Restore Lines finds the outlines in the picture as
it was before the key and draws them again, whole, over what the stack
has made of it since. It is an effect of its own, last in the stack, and
not a setting of the key's: lines the key put back would go through the
effects after it, and Halftone would print them as dots.

**Adding one.** Every effect that cuts the picture (Matte, the keys and
the masks, `EffectKind.cutsPicture`) has a **Restore Lines** button under
its controls, and an item in its ⋯ menu, until something restores its
lines. It adds one (`EditingProject.restoreLines`) at the end of the
stack, or above the first effect after the key that moves the picture (a
Transform or a Distortion), which then moves the lines too, with Against
set to the key. With clips picked together, each gets one. One added from
the library is set against the first cut above it. With Against at None
it finds the lines in the picture that reaches it.

**Finding lines** (first pass). A line is darker than both sides of it
some way across. For each pixel the kernel looks eight ways across, as
far as Widest Line, and takes the darker of the two sides each way and
the lightest of those as the paper; how far the pixel is from the paper
toward black is how much of it is ink. Dark areas, and the edges between
two colors, have no way with two lighter sides, so they aren't lines.

**Cleaning them** (second pass). The ink is blurred a little (Smoothing)
so steps even out, as a share of the strongest ink within about 6 pixels,
so that a line thinner than a pixel, which never reaches black, is as
solid as a thick one. Where even the strongest is faint (Sensitivity), it
is a shadow or texture; where there is too little in all, a speck. With
Affected Only, lines further than about 8 pixels from what the
stack still shows are left out.

**Drawing them** (third pass). The ink is grown by half of Thicken on
each side and drawn in Line Color. With Clean Edges, pixels beside a line
that the key missed, because video keeps color at half the size and the
color past the line bled into them, join what it kept when their hue,
whatever their brightness, is nearer that of the kept pixels around them
than that of the cleared ones, and take the color of the nearest kept
one.

Its limits: a line between two areas as dark as itself isn't found, a
solid black shape wider than Widest Line isn't a line (heavy lashes come
out broken), and narrow dark details can be taken for lines. At a viewer
size below 100% lines a pixel wide are fainter, so it may draw slightly
fewer than the export. Halftone's dots beside a line can be cut or odd
sizes, since it samples the cut picture.

## Testing

`KeyingTests` (Tests/AnimationMeetsVideoTests/Rendering) draws each
effect on pictures whose answer is known, reading back the alpha the
compositor's final frame (flattened onto black) would hide: a green
field with a red square keyed to the square, in shadow too; the defaults
on typical screens and skin; softness and spill; luma darks and brights;
a difference key against a plate; each key inverted; the choker's edge moved 4 pixels each
way and feathered; masks opaque inside, clear outside, half at the edge
of their feather, moved, turned, rounded and inverted; the gradient's
ramp; each alpha tool; Amount 0 a no-op throughout. One test draws a
key through the compositor over a layer below. The shipped-package tests
check that every kernel compiles and the library keeps its order.
`LineRestoringTests` draws Restore Lines through the compositor (a line
cut by a key back over the effect after it, its width with Thicken, lines
away from what is kept, Clean Edges, Lines Only) and checks where in a
stack its button puts it and what it reads.

## Not yet

- **Picking the key color from the viewer** with an eyedropper; for now
  it is set with the color control.
- **On-screen handles** for a mask's feather and roundness. Its center,
  corners, size and angle have handles in the viewer while the mask is
  selected, with its outline drawn
  ([viewer-handles.md](viewer-handles.md#an-effects-own-handles)).
- **Several outlines in one Path Mask** (holes); see
  [pen-tool.md](pen-tool.md#not-in-this-plan). Masks that add to and
  subtract from each other are Combined Mask's parts
  ([mask-designer.md](mask-designer.md)).
- **Light wrap** and edge color correction for composites.
