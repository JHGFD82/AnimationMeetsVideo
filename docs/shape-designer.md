# The Shape Designer

Status: **being built.** Combining shapes, below, is built, and can be set
in the inspector. The designer itself, its tools for drawing shapes and
for a path's points, and its guides come next.

## Combining

A Rectangle, Ellipse, Polygon, Star or closed Path has a **Combine**
setting that joins it to the shapes listed right above it in its clip:

| Combine | What is drawn |
| --- | --- |
| Separate (a new shape's) | Each shape on its own |
| Unite | One outline round both |
| Subtract | What is above, with this shape cut out |
| Intersect | Only where they overlap |
| Exclude | Both, with a hole where they overlap |

- **It stays live.** Every shape is still its own effect, so it can be
  moved, resized and keyframed, and the outline is worked out for each
  frame (`ShapeStep.combined`, with Core Graphics' operations on paths).
  An open path has no inside, so it draws on its own until it is closed.
- **In order.** Each shape joins what those above it made: unite two, then
  cut a third out of both.
- **The first one paints.** One outline has one fill and one stroke, the
  top one's in the list; the inspector says so in place of the others'
  Fill & Stroke. A gradient lies over the whole outline.
- **What keeps shapes apart.** An effect between two shapes, a Transform
  say, has already worked on the first, so the second starts afresh.
  Effects turned off don't count. A shape turned off keeps its place: the
  shapes joined to it draw without it, rather than joining the one above.
- **A shape alone** with Combine set, nothing above it to join, draws as
  it would, and the inspector says so.
- **A shape of no size** adds, cuts and covers nothing, so one can grow in
  from nothing by keyframes.

`[Effect].shapeGroups` says which shapes go together. Text and SVG
drawings, which paint their parts in colors of their own, can't be
combined.

### Merging and dividing

Both make paths of what is drawn at one moment, which the pen can edit,
and leave behind the settings and keyframes that made it:

- **Merge** (`mergeShapes`) turns a combined shape into its outline.
- **Divide** (`divideShapes`) cuts shapes along each other's outlines and
  makes each part a shape, painted as the one in front there was.

A path holds one outline ([pen-tool.md](pen-tool.md)), so a result with a
hole or several pieces is several paths, joined by Exclude. They keep the
first shape's Position, which the clip's anchor is measured from, so the
clip goes on turning about the same place.
