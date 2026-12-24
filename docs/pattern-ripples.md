# Pattern ripples

**Status: built, all five steps of [Building it](#building-it).** Ripples
are added and set in the inspector, by handles in the viewer and by
scripts, and are drawn, saved and exported. The owner has [settled three
choices](#settled). What was measured ahead of building it says so.

A ripple is a wave that crosses a [pattern](pattern-designer.md) and
changes each instance as it passes: tiles swell, shrink, turn, fade or
take a color one after another, not all at once. Today everything that
moves in a pattern moves the same way in every instance.

## What it does

Every instance has a **strength** from 0 to 1, by how far the wave is in
passing it. At 0 it is exactly the instance the pattern has now. At 1 it
is changed by the whole of what is set, and between them by a part of it.

**Add a Ripple**, in a new Ripple group of the pattern's inspector, starts
one that already shows something, as Add a Loop does: **Swell**, **Shrink**,
**Turn**, **Fade** or **Color** (`PatternRippleStart`). Each only fills in
the settings below. A pattern of one frame is given a second, as a loop
does. **Remove**, in the ripple's menu, takes it away. Swell starts at 120%:
a pattern is drawn a layer at a time, so tiles of one color that grow over
each other run together, and at 150% most of Bricks was one flat color.

| Setting | What it is | At first |
| --- | --- | --- |
| **From** | *Point*: rings going out from it. *Direction*: straight waves. *Random*: each instance at a moment of its own | Point |
| **Point** | Where the rings start, in the pattern's pixels from its middle; also a handle in the viewer | 0, 0 |
| **Angle** | Which way straight waves go; also a handle | 0° |
| **Length** | From one wave to the next, in the pattern's pixels | Four of the wider stride, as the Offset shows it |
| **Width** | How much of the Length the wave takes up. Below 100% the instances rest between waves | 100% |
| **Waves per Loop** | How many pass in the pattern's Duration, a whole number. Below zero they go the other way; 0 stands still | 1 |
| **Shift** | Moves the waves along by a part of a Length | 0% |
| **Amount** | How much of the change is made | 100% |
| **Scale**, **Turn**, **Move**, **Opacity** | The change to an instance's shape and place | None |
| **Tint**, **Tint By**, **Hue**, **Saturation**, **Brightness** | The change to its colors, as in [Alternating colors](pattern-designer.md#alternating-colors) | None |

All but From and Waves per Loop have keyframes. Waves per Loop doesn't
because a wave whose speed changes would no longer come round. For that,
set it to 0 and keyframe Shift, with eases; Shift from 0 to 100% is one
wave. Amount from 0 to 100% brings a ripple in.

**A pattern can have several**, as two stones make in a pond. Each has all
the settings above, a name and a switch, and is changed, moved and removed
in a list. An instance is changed by all of them, each by its own strength
there: Scales and Opacities multiply, Turns and Moves add up, and colors
are changed by one and then the next, which is the only thing their order
matters to. Together they never scale past 400%.

For an instance whose center is at a distance `d` from the Point, or
along the Angle:

```
p = d / Length − Waves × time / Duration − Shift
f = p − floor(p)
strength = Amount × (½ − ½ cos(2π f / Width)) where f < Width, else 0
```

It starts and ends at rest without a corner, so no instance jerks. Random
takes for `d / Length` a number from a hash of which instance it is, the
same on every Mac. Two Randoms differ.

**An instance changes about the center of its cell**, in the cell's own
directions, before the layout places it. So a Turn goes the other way in
a flipped instance and a Move goes six ways on Six Turn: the change
follows the layout, as the art itself does. The center is the cell's as
set, not that of the art's outline, which would wander as the art moves.

## Loops stay loops

**The wave goes by where an instance is, not by which one it is**,
measured in the pattern's frame after the Offset. A whole number of waves
in the Duration brings each place back to the strength it began with. A
one-click scroll or turn ends with some instance, turned and colored the
same, in every place the first frame had one. (Colors come round with a
scroll; a turn is of a whole circle.) Both together therefore
still end as they began. Tried with a scroll of two strides and two waves:
the places and strengths were the same at both ends; with strengths going
by instance they weren't. Changing the Duration keeps the loop, since the
waves are counted by it.

Two things follow:

- **Random goes by instance**, since there is no other way for it to stay
  with one that moves. Its twinkle loops by itself, and so does a full
  turn, but not a scroll. The inspector says so when there are both
  (`PatternSetup.randomScrolls`).
- **Contents moves the waves with the pattern**, as it moves everything
  made before it ([Three places to
  animate](pattern-designer.md#three-places-to-animate)). A scroll of
  whole strides there no longer ends as it began, unless it is also a
  whole number of Lengths along a Direction. The clip's Pattern group
  says so when its pattern has a ripple; scrolling with the Offset is the
  way to do it.

## Gaps

The designer's first promise is [no seams](pattern-designer.md#no-seams).
A ripple keeps it wherever the change allows, and where it doesn't, the
gap is what was asked for:

| Change | Art that covered the plane |
| --- | --- |
| Colors | Still does. Nothing moves |
| Scale of 100% or more, alone | Still does: a cell is convex, so one grown about its center covers where it was. Neighbors overlap |
| Scale under 100%, Turn, Move | Gaps open, showing what is behind |
| Opacity | See-through where it fades |

- **A layer can hold still**: *Not in the Ripple*, with a clip on it
  selected, beside *Same Colors in Every Instance*. A background on such a
  layer shows in the gaps in place of what is under the clip. The
  inspector offers this in a note when a change opens gaps.
- **Check looks at the pattern at rest**, as it does now, because that is
  where a gap is a mistake. It adds "The ripple opens gaps" where the
  table says so and the art left nothing of the cell bare. It needn't look at every frame for a ripple's sake.
- **Which is on top** where instances overlap is the table's order, as for
  overhanging art, and not the larger one. Going by size, two neighbors
  would change places suddenly, at the moment they were equally large.

## Drawing it

Each instance is already handed to the fill and to the Metal pass with a
transform of its own, so a ripple changes what is in that list and not how
it is gone through. `PatternGeometry.placed` works out the strength from
the instance's center and puts the change before the placement. It looks
as far past the picture as Scale and Move can bring an instance in from.
An instance scaled to nothing is left out; one faded out is not, below. One at strength
0 keeps its placement to the bit.

- **Colors.** The change is one 3 × 3 matrix, `ColorChange`, mixed with
  the identity by the strength, multiplied for several ripples, and applied
  after the instance's coloring. Both kinds of drawing already look an
  instance's coloring up in a list; under a ripple the list has an entry
  for each instance (`PatternDraw.instances`). A layer that keeps the *Same
  Colors in Every Instance* keeps them in a ripple too, but fades.
- **Opacity.** Each instance carries its own. A path's instance is filled
  as a see-through paint is, its color divided by how much it covers, so
  tiles that fade alike have no line between them where they are cut to the
  cell. Shapes laid over each other in an instance fade as one. Art with
  parts of different opacities is made a picture first, for the same
  reason. Each layer fades by itself, so a background shows through what
  is over it as both fade. An instance faded out keeps its place, or its
  neighbors' art would be taken for what is there.
- **How art is drawn goes by what a ripple can do**, not by how strong it is
  just then, or art would go from paths to a picture partway through a
  wave.
- **Nothing moving** (colors and Opacity only) is drawn by today's code
  paths, each point still being one instance's.
- **Cut to Cell, of paths.** Cut to the cell first and moved after, so the
  cut moves with the art. The union fill gives the alpha, as now. For the
  colors the instances are laid one over another, as overhanging art is,
  since they may overlap and can no longer be added up.
- **Cut to Cell, of pictures.** Today's pass gives a point to the instance
  whose cell it is deepest in, which is right only while cells don't
  overlap. A pattern that moves takes another way through it (`layered` in
  `PatternKernels.swift`): a point is the last
  drawn instance's whose cell it is in, and none's in a gap. Every edge
  pixel is still shared out by its 64 points, so nothing is smoothed
  twice. A point within a rounding error of a cell counts as in it. Each
  instance is read at the detail its own size needs, and the art's picture
  is made as large as the largest instance.
- **Overhanging layers** are drawn as they are.
- **Effects that read around a pixel** work on the instanced picture, so
  they see the rippled neighbors. Those before that line are worked out
  once, at rest. So are those with a place in the frame, a gradient or a
  mask, and what is before them: no two instances have the same waves
  around them, and drawing each among its own would take a picture for
  every one. The ripple is then put on each instance as the picture is
  given to it.

**A swell needs one more thing.** Tiles grown by very little have edges
almost on top of each other, which the fill rounds apart. Tried on grids
and hexagons at 1,600 sizes, turns and strengths, up to a tenth larger:
3,600 of 419 million pixels fell short of opaque, the worst at 251 of 255,
a speckle too faint to place and still a seam. With the resting cells
joined into the same path none did. So where every ripple's change is only a
Scale of 100% or more, and a layer's art fills its cell, its resting cells are
joined in for the alpha. Art that only partly fills its cell doesn't get
this, since its resting outline might show; where it meets itself it can
be short by as much as that.

The app's own drawing did the same: of 1,153 pictures of swells from
100.003% to 100.1%, 22 had speckles, of 254 in 255, and with the resting
cells none did. `aTinySwellHasNoSpeckles` keeps the places found.

**Too small to see.** Below 8 pixels a cell fades into the average color
of its period, and a ripple has no one period. The waves are far larger
than the cells, though, and should still be seen. Since a change of color
is linear, the average of a changed instance is the changed average, so one
average at rest is enough: each pixel changes it by the strength at that
place, one ripple after another (`PatternAverage.rippled`). Random uses its
mean strength. Instances made smaller leave the average that much fainter;
Turn and Move leave it as it is. Where several layers fade, the average fades as one layer
does, and a layer that keeps its colors or holds still isn't told apart.

**What it costs.** Measured with `PatternBudget` on an M4 Pro on 23 December
2026, the middle of three runs, a whole frame of 1,000 instances in
milliseconds:

| Frame | Art | At rest | Three colorings | Rippling color | Color and Opacity |
| --- | --- | --- | --- | --- | --- |
| 1080p | Paths | 7.3 | 14.4 | 14.8 | 21.4 |
| 1080p | Footage | 16.0 | 20.7 | 20.7 | 26.2 |
| 4K | Paths | 11.2 | 24.7 | 24.7 | 38.8 |
| 4K | Footage | 26.8 | 35.2 | 34.9 | 45.4 |

So a ripple of color costs what alternating colors do, and Opacity a third
fill on top. At 1080p both together keep up with 30 frames a second and not
with 60. The budget, 8 ms and 12, is for a pattern at rest.

The same for instances that move, with a Scale up to 150%:

| Frame | Art | At rest | Swelling | Swelling, turning and color |
| --- | --- | --- | --- | --- |
| 1080p | Paths | 7.1 | 8.0 | 17.1 |
| 1080p | Footage | 16.1 | 20.6 | 29.2 |
| 4K | Paths | 11.2 | 12.0 | 28.5 |
| 4K | Footage | 27.1 | 35.6 | 50.7 |

Scale stops at 400%, past which overlaps cost more than they show.

## In the designer

- **The Pattern view shows the ripple**, playing and at rest, with a
  **Show Ripple** switch beside the other view options while the pattern
  has a ripple that is on. It is only a view: the pattern's clips and
  exports always have it.
- **Art is edited at rest.** Its handles, the pen, snapping and Joins go by
  the instances as the layout places them. Drawn over moved ones they would
  be beside the art, so Art with Neighbors, where art is edited, never has
  the ripple, whether or not anything is selected; the Pattern view, which
  has the ripple, never has the art's handles. A badge says **Ripple Shown
  at Rest** in the first, and in the second with Show Ripple off. Its Show
  button, as turning on Show Ripple, goes to the Pattern view.
- **Adding a ripple goes to the Pattern view**, or in the designer's first
  view it would seem to do nothing.
- **Handles**, in the Pattern view with Show Ripple on, of the ripple whose
  settings were opened last, in place of the Offset's: the Point, and a
  diamond for the Length, and for straight waves their Angle too. It is a
  quarter of a Length out, since a whole one is often past the edge of the
  picture; a thin ring, or two lines, show the whole one. Shift keeps the
  Point to an axis and the Angle to steps of 15°, and Option moves finer.
  Random has none. Closing the settings brings the Offset's back.
- **Keys and VoiceOver**: Tab goes from one to the other. The arrows move the
  Point; on the Length left and right change it, and up and down turn
  straight waves, or change it too where there is no Angle. Everything they
  do can be typed in the inspector as well.
- **The graph editor** has the ripple's keyframed settings, from the menu of
  each one's row, as the cell's and the Offset's.

## The model

- `PatternSetup.ripples` is a list of effects (`EffectKind.patternRipple`),
  each with an ID, which are on no clip. They follow the cell's effect in
  `Timeline.cellClip`, by which the compositor has a pattern's keyframes at
  each moment, so a changed or added ripple is patched into the picture
  without the viewer's item being built again.
- A ripple's keyframes are reached by `AnimatedParameter.patternRipple`,
  with its ID, as the cell's are by `.patternCell`. They go with the end of
  the Duration as a loop's do.
- The file has `ripples` in a pattern that has some, so other patterns'
  files don't change and there is nothing to convert.
- `TimelineLayer.holdsStill`, beside `keepsColors`. Such a layer is drawn
  as the pattern without its ripples (`PatternDraw.holding`).
- `PatternRipple` is one ripple at one moment, and gives an instance's
  strength from its center; `InstanceChange` is what all of them make of
  that instance. It is worked out without drawing, so its rules
  are tested without it.
- **A pattern whose waves move isn't still**, even with no keyframe and
  only shapes in it: `isStill`, `changingRanges`, the render key and
  `CompositionKey.stillPatterns` must all count it, or the viewer holds
  one frame. Placed, it then loops at the end of its Duration where a
  still pattern has no end. With 0 waves and no keyframes it is still.
  Check asks whether it is still *without* the ripple.
- Editing through instances (`PatternInstancing`), Joins, Follow Art and
  Fit Cell to Art go by the pattern at rest.

## Building it

Each step is a change that can be merged alone.

1. **The waves** (built). `PatternRipple`, the controls, saving, stillness. Tests:
   the first frame and the one after the last are the same for every From
   and layout, with a one-click scroll and turn; files without a ripple
   are unchanged; a moving one is never held.
2. **Colors and Opacity** (built), which move nothing: the matrix for each
   instance, and small cells. Tests: art that covers the plane is opaque.
3. **Scale, Turn and Move** (built): the paths' order, the pictures' new pass, the
   resting cells joined in, instances from outside the picture. Tests:
   swells of what `PatternSeamTests` draws, from 100.001% to 200%; paths and
   pictures each against where every instance's cell should be; strength 0 is the same to the bit
   as no ripple. Then `PatternBudget`.
4. **The inspector** (built): Add a Ripple, the list, the settings, scripts, *Not in the Ripple*, the
   notes and Check's line.
5. **The viewer** (built): handles, Show Ripple, Shown at Rest.

Steps 1 to 3 offer nothing in the app by themselves.

## Settled

By the owner, on 23 December 2026:

1. **Art is shown at rest while it is selected**, not rippling with its
   handles beside it.
2. **The layout's order decides what is on top** where instances overlap,
   not their size, which would flicker as neighbors pass each other.
3. **Several ripples**, not one.

## Left for later

- **A single wave** that crosses once and is gone, to reveal or clear a
  pattern.
- **A change that goes one way**, such as a full turn as the wave passes,
  where it now turns there and back.
- **Whole rosettes moving as one**: a strength for each stride, not each
  instance.
- **Waves driven by sound**; Audio Keys on Amount is a start.
- **Instances playing at different times.** Footage has to be read at each
  delay, as Echo does.
