# Designer backdrops

Status: **built** for the Keyframe Designer, with placeholder art. The
other designers' are planned, but for Beat Match, whose waveforms
already fill it.

The designers' cards look much alike. A picture of the tools of its
trade behind a designer's work area says which one is open at a glance,
beside its glyph and the line in its tone (`Design.ToolTone`). The
Keyframe Designer's is a drafting table: a French curve, and a spline
held by its lead weights.

## How it is shown

`DesignerBackdrop` draws the art behind the plot of the graph and its
time row. The toolbars, the methods and their settings stay solid: they
are read more than looked at.

- **At its own size**, a unit of the art to a point, from the bottom
  right corner. The cards' shapes vary too much to scale one picture to
  them, and the left is where their labels and settings are. A larger
  window shows more of it, upward and to the left.
- **Still**: it doesn't scroll or zoom with the graph.
- **Dimmed** to 30% (`DesignerBackdrop.strength`) over the `sunken`
  surface.
- **Decoration**: it takes no clicks, VoiceOver skips it, and it goes
  with "Increase contrast" on.

## Drawing one

- A one-page **PDF, 3000 × 1500 points**, for a window filling a 6K
  display. An area wider than that has the bare surface left of it, so
  its left edge is best near `#14171B`.
- What matters goes in the **bottom right, 790 × 320** for the Keyframe
  Designer, which the smallest window shows with the card at the height
  it opens at. The rest is sparser.
- **Nothing brighter than `#7A7A7A`**, just under mid-gray, or small
  labels stop reading over it. `DesignerBackdropTests` fails on art that is too
  bright.
- Large, simple shapes: fine lines look like curves and keyframes.
- Text as outlines, and no blurs or filters.

To replace the Keyframe Designer's, put the new file in place of
`Resources/Backdrops/keyframe-designer.pdf`. Another designer's is a
file there, a case of `DesignerBackdrop.Art`, and the backdrop behind
its work area.
