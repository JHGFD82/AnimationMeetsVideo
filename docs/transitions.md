# Transitions

Status: **implemented**; the options and the six kinds added on 2026-12-30
(Light Leak, Halftone, Whip Pan, Slices, Doors, Speed Lines) not yet tried
by hand. 31 kinds of picture in five categories, each
with the settings it needs, drawn the same in the viewer, background
renders and export, and three of sound in a sixth (see
[Sound](#sound)). How transitions are placed, joined across cuts, resized and
curved is in [timeline.md](timeline.md#transitions); this document covers
what each kind does and how it's drawn.

## Counting kinds

A kind is a different way of getting from one picture to the next. Two
transitions that differ only in timing (length, curve, keyframes) or in a
setting (direction, color, center, shape, count, amount) are the same
kind. So there is one Wipe with a direction, not four wipes.

## Categories and kinds

The transitions panel groups kinds by what they do to the pictures. Each
is shown partway between two drawn sample pictures
(`TransitionSamples`), drawn by what draws the
[Transition Designer](transition-designer.md)'s kinds, and plays under the
pointer.
"Before" is the picture the transition starts on, "after" the one it ends
on (see [Two pictures](#two-pictures)).

### Dissolves: the pictures are blended; nothing moves

| Kind | What it does | Settings |
| --- | --- | --- |
| Cross Dissolve | Fades one picture into the other. | |
| Film Dissolve | The picture after shows brightest parts first (`LumaReveal`). | Soft edge, reverse (darkest first) |
| Dip to Color | Fades out to a color, then in from it. | Color (black), hold |
| Additive Dissolve | Each picture stays at full strength through its half, so the middle is both added, as a film lab's. | Glow |
| Channel Dissolve | Red crosses over first and blue last, so color fringes pass through. | Spread (50%), reverse (blue first) |
| Blur Dissolve | Both pictures blur toward the middle while they cross, up to 6% of the width at full amount. | Blur (50%), glow |
| Light Leak | Glows of a color sweep across as light spilled on film does, while the pictures dissolve behind them. | Color (orange), direction (right), brightness (70%), soft edge, seed |

### Wipes: a shape uncovers the picture after; neither picture moves

| Kind | What it does | Settings |
| --- | --- | --- |
| Wipe | A straight edge moves across. | Direction (right), tilt, soft edge, edge line and its color (black) |
| Iris | A shape grows from a point until it covers the frame. | Shape: circle, diamond, box, hexagon, star or heart; center, soft edge, turns, reverse (closes on the picture before) |
| Clock Wipe | A hand sweeps clockwise from twelve o'clock. | Center, start angle, hands (1), soft edge, reverse (counterclockwise) |
| Blinds | Strips across the way it moves, each opening from its side. | Direction (right), strips (8), stagger (one after another), soft edge |
| Grid | Cells turn over one after another, one at a time or several. | Columns (8), order: random, diagonal from the top left or center out; cell fade (30% of the transition), seed |
| Matte Wipe | Reveals the brightest parts of a map first. | Map: noise (a pixel dissolve) or the first frame of a video in the project; soft edge, grain size (50%), seed, reverse (darkest first) |
| Halftone | Dots in rows, as in print, grow until they meet, those on one side first. | Direction (right), dots across (24), stagger (50%) |

### Moves: the pictures move flat on the screen

| Kind | What it does | Settings |
| --- | --- | --- |
| Slide | The clip slides in over the picture under it, or out off it. | Direction (right), overshoot, fade (0%) |
| Push | Both move together, the picture after pushing the other off. | Direction (right), blur |
| Split | The picture before opens in two halves: sideways for left or right, up and down for up or down. | Direction (right), next settles (the one after starts larger) |
| Zoom | The clip grows from its center as it fades in, or shrinks to it as it fades out. | Center, start size (0%), fade (100%), turns (0), overshoot, blur, before zooms (the other picture grows too, up to three times) |
| Cross Zoom | The pictures rush past with a zoom blur. In & Out: the one before rushes toward the camera and the one after settles out of the same rush. Forward: the one before grows to three times its size and the one after grows into place from a third. Back: the reverse. | Motion (In & Out), center, blur (50%), color fringing (0%), bulge (0%) |
| Spin | The clip turns about its center while it grows and fades. | Center, turns (1), start size (0%), fade (100%), overshoot |
| Whip Pan | The camera whips round: both pictures rush by, blurred along the way, and change where it is quickest. | Direction (right), blur (60%) |
| Slices | The picture before is cut in slices that slide off the one after. | Direction (right), slices (8), stagger (50%), alternate ways (on) |

### 3D: the pictures move in space, in perspective

| Kind | What it does | Settings |
| --- | --- | --- |
| Flip | Turns over like a card, the picture before on its front and the one after on its back. | Direction (right): left or right turns about an upright axis, up or down about a level one; perspective (50%), pull back, color behind (black) |
| Cube | Two faces of a cube turn a quarter turn; the pictures travel in the direction set. | Direction (right), perspective (50%), pull back, color behind (black) |
| Page Curl | The picture before peels away like a page. | Direction (right), curl size (50%), tilt |
| Doors | The picture before opens as two doors onto the one after: away from us for right and down, toward us for left and up; hung at the sides for left and right, at the top and bottom for up and down. | Direction (right), perspective (50%), reverse (the one after closes over the one before) |

### Stylized: the pictures themselves are altered

| Kind | What it does | Settings |
| --- | --- | --- |
| Pixelate | Blocks grow to their largest halfway, where the pictures change, then shrink. Up to a tenth of the width at full size. | Block size (50%), hold |
| Ripple | Rings spread from a point and carry the picture after in. | Center, wave height (50%), wave width (50%) |
| Speed Lines | Lines rush in from the edges as in a comic, and the cut is under them. | [Fill](#speed-lines-fill) (color), color (black), center, coverage (70%), bulge (0%), lines (60), blur (0%), seed |
| Glitch | Color channels pull apart and bands tear sideways, most in the middle; the cut is halfway. | Intensity (50%) and those [below](#glitch) |
| Morph | Both pictures are pulled along the motion between them while they dissolve, so a shape moves across instead of fading twice. | Motion (100%) |

Moves and 3D kinds start with the Easy Ease curve, the rest with Linear.

### Glitch

Each part of the glitch is set on its own, and all of them follow
Intensity, which rises to the middle and falls again:

| Setting | What it does |
| --- | --- |
| Color split (50%), split angle (0°) | Red and blue part, up to 4% of the width each way |
| Tears (6), tear height (50%), tear distance (50%) | Bands torn sideways, more and more of them from the picture after |
| Blocks (0) | Blocks on a grid that show the wrong part of either picture, as in a damaged video |
| Edge distortion (0%) | The picture's own outlines torn sideways in small jagged steps, with what is even left as it is |
| Wobble (0%) | Rows swinging from side to side |
| Vertical roll (0%) | The picture now and then jumps up or down and comes round again |
| Noise (0%) | Static |
| Scan lines (0%) | Every other line darkened |
| Color crush (0%) | Fewer shades of each color, down to two |
| Flashes (0%) | Now and then brighter, or negative. Strong ones can trouble people sensitive to flashing light |
| Changes (24) | How many times the breaks change over the transition |
| Seed (0) | Another number gives other breaks; the die picks one |

With the rest at their defaults it is the glitch as it was before it had
them.

### Speed Lines' fill

What the lines show (`TransitionFill`):

- **Color**: one color.
- **Gradient**: from one color to another, **Along Lines** (out from the
  center) or **Across Frame** (at an angle). Two colors, drawn by Core
  Image; it isn't the gradient of a shape's Fill, with its stops.
- **Other Clip**: the clip on the other side of the cut, playing: the one
  after shows through the lines until the cut, and the one before from
  then on. It costs nothing more, as both are drawn already.
- **Footage**: a video of the project, from **Starts at** seconds in. It
  plays at its own speed, whatever the transition's curve, without sound,
  fills the frame and is cut to its shape. Its frames are read as the
  composition is built (`MatteMaps`, `FillFootage`), at most 1280 on the
  longer side and 20 seconds, then its last frame is held; the last twelve
  stretches read are kept in memory as JPEG. An export stops if it can't be
  read; the viewer shows the color.

**Bulge** swells the picture under the lines and **Blur** streaks picture
and lines toward the center, both most in the middle.

## Settings

Set in the inspector, under the transition's length. Every transition
carries the same fields (`TransitionOptions`); each kind lists those it
offers (`TransitionKind.settings`), and only those are saved, in the
transition's entry in `project.json`:

```json
{ "kind" : "iris", "duration" : "1s", "shape" : "diamond", "center" : [0.25, 0.5] }
```

Centers are fractions of the frame from its top left; colors are red,
green and blue from 0 to 1, in the timeline's encoded values. Changing a
transition's kind keeps the settings both kinds offer.

Settings that are one number, or a switch, are in a table
(`TransitionNumber`: its name, range, unit and help), and each kind lists
those it offers (`TransitionKind.numbers`) with its default
(`TransitionKind.standard`). The inspector's rows, the project file, the
clamping and the render key all go by it, so a new one is a case there and
what draws it. Only those set to something else than the default are kept,
saved (under `settings`) and in the key, so an old project draws as it did
and its renders stay good, and **a default must never be changed**. **Reset
Options** puts all of a transition's options back.

```json
{ "kind" : "glitch", "duration" : "1s", "amount" : 0.5, "settings" : { "noise" : 0.4, "seed" : 42 } }
```

Projects saved when each wipe and slide direction was its own kind (`wipeLeft`,
`slideRight`, ...) load as Wipe or Slide with that direction.

## Rendering

Every transition is drawn by `LayeredCompositor`, in the viewer and in
export, below the clip's effect stack (see [effects.md](effects.md)).

### On the clip alone

Cross Dissolve, Wipe, Slide, Zoom and Spin set the opacity, transform and
crop of the clip's finished picture (`EdgeTransitions.effect`). The film
dissolve keys it on brightness (`LumaReveal`). A Wipe with a tilt, a soft
edge or an edge line, and a Zoom that blurs or zooms the picture before,
need both pictures instead
(`TransitionKind.drawsTwoPictures(with:)`).

At a joined cut the clip is on the same layer as the one it joins, and a
see-through clip drawn over that would let it show until the transition
ended. So `JointMix` lets as much of the other clip go as the transition
has covered: what an opaque clip filling the frame would cover, put
through the same transition. What shows there instead is what is beneath
the layer, which a Blending step reads alone too. Solid clips come out as
if one were drawn over the other (F255).

### Two pictures

The other kinds need the picture before as well as the clip
(`TransitionKind.drawsTwoPictures`). `LayeredCompositor` gives them two
whole pictures:

- On a way in, before is what's under the clip (lower layers, with the
  outgoing clip's extra frames over them at a joined cut) and after is
  the clip over the lower layers. A retimed clip's extra frames play on at its speed at that
  end, backwards for a backwards clip, through its own time map
  (`retimedPlacement` over a range past its end; F165).
- On a way out, before is the clip over the lower layers and after is
  what's under it, the incoming clip's extra frames included.
- So at a joined cut neither clip is in the other's picture. One that is
  see-through shows the layers under both, and the clip before is gone as
  soon as the transition has moved on to the picture after (F254). A
  Blending step reads the lower layers alone there too.

`TransitionRenderer` draws the frame between them, which replaces both
(`Drawing` in `LayeredCompositor.swift`, after the clip's shutter). Each
frame's transition state (`TransitionFrame`) is part of the render
cache's key. On a pass-through nested clip, before is what's under it
and after is its layers drawn over that.

- **Wipes** draw a mask with Core Graphics (`TransitionMasks`), at most
  640 points wide and scaled up smoothly, and show the picture after
  through it. A Wipe's tilted or soft edge is a gradient at full size.
- **Matte Wipe** maps are noise, generated by Core Image and the same
  every time, or a video's first frame. Video frames are loaded while
  the composition is built (`MatteMaps`), since the compositor draws
  synchronously, and each composition keeps those it was built with
  (`MatteMapSet`, on its instructions): a later build reading another
  version of the file, as the viewer's does after Replace Media while
  an export runs or waits, doesn't change it. The latest version read
  of each is kept for the next build. That file's stamp is part of the
  render key. A map that can't be read falls back to noise
  in the viewer; an export stops and names it, missing or unreadable.
  The video counts as used by the timeline: removing it from the project
  is asked about, and pasting the clip into another project brings it.
- **Flip and Cube** turn each picture in space, project its corners from
  a camera twice the frame's size away (from four times at 0%
  Perspective to once at 100%), and place it with Core Image's
  perspective transform. Page Curl and Ripple use Core Image's own
  transitions. Ripple's waves only move the pictures, which go on past
  their edges for it, and light nothing (F256).
- **Cross Zoom** going Forward or Back mirrors the picture that is
  smaller than the frame past its edges (`mirrored`), so nothing bare
  shows around it. Its bulge (Core Image's bump) swells an enlarged
  picture and pinches a shrunk one, so it adds to the zoom rather than
  undoing it. Color fringing scales each color about the center, on the
  two pictures mixed. Both, like the blur, are strongest halfway.
- **Glitch** draws its breaks from a fixed sequence that changes 24 times
  over the transition unless set otherwise, and depends on the seed and the
  moment alone, so every render of a frame is the same
  (`TransitionGlitch.swift`).
- **Morph** measures, for each frame, the motion at each point of that
  frame (`BlockMatchFlow`): the move that best lines up the picture
  before, looked at back along the share of the move made, with the
  picture after, looked at forward along the rest. It matches 4-pixel
  blocks of gray copies 192 points wide, coarse to fine. Where a shape
  crosses a plain background it prefers the move that lines up what
  stands out. Each picture is then warped part way along that motion
  (`MorphFlow`), by a kernel Core Image compiles at runtime from Metal,
  or from its older kernel language where it can't compile Metal, and
  the two dissolve. Optical flow such as Vision's isn't used: it gives
  motion at points of the picture before, which leaves nothing where a
  shape passes through, and it needs hardware a virtual Mac may lack.
  If the kernel can't compile, a morph is a cross dissolve.

### Sound

The clip's sound fades in and out under its transitions, and crossfades
at a joined cut; see [audio.md](audio.md#under-transitions).

The **Audio** category holds transitions of sound alone, for clips that
make sound and draw no picture: audio files, detached sound, and a
nested timeline's detached sound (`TransitionsTaken`). A clip with a
picture takes only the other five categories, and a sound clip only
these. Each fades its sound with one shape (`TransitionKind.soundShape`,
an `AudioCrossfade`), at an open end from or to silence as at a joined
cut, where the two clips' sounds crossfade over their spare sound as
pictures do over spare footage:

- **Crossfade**: an S-curve, easing each sound out and in.
- **Equal Power**: each side 3 dB down at the middle, so two
  different sounds stay as loud throughout.
- **Linear**: the gain changes at a steady rate.

Their shape takes the place of a curve, so they have no curve to edit,
and an expanded joint of them has no sound lane to pick another shape.
They draw nothing: dropped on a clip with a picture by a paste, they
leave it as it is.

### Limits

- A clip in a pattern, or an adjustment layer, is drawn over the clip it
  joins, so where it is see-through that shows until the transition ends.
- A transition drawn from two pictures acts on the whole frame of the
  timeline the clip is in, even on a clip its stack has scaled down.
- It is drawn after the clip's Shutter, so motion blur covers the clip's
  own motion but not the transition's.
- Additive Dissolve, Channel Dissolve, Light Leak, Glitch, Doors, Flip and Cube, and a Cross
  Zoom with color fringing, draw over black where their pictures are
  transparent, so they are opaque.
- A Morph between shots that share nothing moves little and looks like
  a dissolve; it's for matched shots. Its motion is coarse, a block 1/48
  of the frame wide, so fine detail moving differently from its
  surroundings blurs rather than moves. It measures motion on every
  frame, on the CPU, so it's the slowest kind to preview until its
  render is done.

## Not yet

- A matte wipe that plays its video along with the transition, or reads
  another layer, rather than one still frame.
- Keyframes on a transition's options.
