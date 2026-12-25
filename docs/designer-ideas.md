# Designer ideas

Status: **ideas**, none designed or built. The designers that could come
after the Motion, Keyframe, Mask, Beat Match and Pattern Designers, what
each would add to what the app has, and what is open. One that is taken up
gets a document of its own, and leaves this list.

A designer earns its place when the thing it makes is awkward to make in
the inspector: when it wants the picture, a curve or a sound beside its
controls, or tools of its own.

| Designer | Why | Size |
| --- | --- | --- |
| [Text](#text) | Animating letters means typing into about ten number fields a behavior | Medium |
| [Shape](#shape) | Drawing works, but combining shapes, picking many points and guides by the points of a path don't exist | Large |
| [Waveform](#waveform) | Many settings that only make sense seen moving with the sound | Medium |
| [Color](#color) | No scopes, histogram or eyedropper, and no way to match shots | Large |
| [Transition](#transition) | Centers are set with sliders, and the picture transitions have no previews | Small |

## Text

The letters on the picture, with the range a behavior acts on and its
pivots dragged on them, its pattern as a curve, and the stretch looping
while it is adjusted. Behaviors only turn letters today; moving, scaling
and fading them could come with it.

## Shape

A place to draw and build a shape, with everything about it at hand:

- **The pen**, as the viewer has it ([pen-tool.md](pen-tool.md)).
- **Shape tools**: Rectangle, Ellipse, Polygon and Star drawn by dragging
  on the picture. Today they are added at a set size and changed from
  there.
- **Tools for vertices.** Points can be moved, added, removed, converted
  between corner and smooth, and picked together with Command. New would
  be a marquee to pick them, scaling and turning the picked points,
  aligning and spacing them, joining and cutting paths, and rounding a
  corner.
- **Guides** that show while drawing and dragging, for the **centers,
  edges and vertices** of the other shapes. The viewer already snaps to
  the frame's and the visible layers' boxes (corners, edges and middles)
  and to guides ([viewer-handles.md](viewer-handles.md#snapping)); a
  path's own vertices, and points in line with one another, would be new.
- **Pathfinder**: Unite, Subtract Front, Intersect, Exclude and Divide.
  Planned as path operations in
  [graphic-layers.md](graphic-layers.md#strokes), with Core Graphics' own
  operations on paths, which cover all but Divide.

What it stands on first: a path holds **one outline** today, and most
pathfinder results have several, or holes
([pen-tool.md](pen-tool.md#not-in-this-plan)). Open too is whether a
combination stays live, its shapes still editable and keyframed, as the
Mask Designer's parts do, or is worked out once into a path. Live suits an
editor that animates; the parts, Regions and card of
[mask-designer.md](mask-designer.md) could be what it is built from.

## Waveform

A sound drawn as a wave, bars, ring or spectrogram is a
[Waveform effect](waveform-effect.md) today, with eleven graphs, sixteen
presets and its settings in the inspector. A designer would give it:

- **The sound beside the picture**: its spectrum live, with the Frequency
  range and Floor dragged on it, as the EQ's graph does for its bands
  ([equalizer.md](equalizer.md)).
- **A loop of a loud and a quiet stretch** to adjust by, since a style
  that suits one often fails in the other.
- **The graphs and presets drawn from the sound chosen**, rather than a
  made-up one, to compare before picking.
- **Attack, release and smoothing as a curve** over the level they shape.
- **A drawn path as its shape**, beside Line and Radial, from the pen or
  the Shape Designer.

## Color

Scopes and a histogram beside the picture, an eyedropper, and matching one
shot to another over the effects in
[effects-correction.md](effects-correction.md).

## Transition

The kinds as moving previews made from the two clips of the cut, centers
dragged on the picture, and the progress as a curve
([transitions.md](transitions.md)).

## Order

Text first: it is the most used of these and needs nothing underneath it
changed. Shape next, starting with paths of several outlines, which the
pathfinder needs and Waveform's drawn paths can share the pen of.
