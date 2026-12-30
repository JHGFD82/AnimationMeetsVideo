# The Shape Designer

Status: **built**, not yet tried by hand. The Shape tool and the guides
work in the viewer without the designer, and Combine can be set in the
inspector.

## The designer

A card along the bottom of the editor, under the viewer, which goes on
working (`UI/ShapeDesigner`). It opens on a clip with a Rectangle, Ellipse,
Polygon, Star or Path: from the Design menu, the clip's menu ("Shape
Designer…"), VoiceOver's actions, or the effect's ⋯ menu, on the shape
picked there and otherwise the one in front. Everything done in it is one
undo step once Done, and Cancel puts it all back.

- **Along the top**, Play and a loop of the clip; the tools, the viewer's
  own in one strip: the arrow, the pen, and each shape the Shape tool
  draws; and what acts on the shapes picked. `ShapeCombineBar` has Unite,
  Subtract, Intersect and Exclude, Separate, Merge and Divide, or one menu
  of them where there isn't room. **Group** (`ShapeGroupButton`) keeps the
  shapes picked together ([Groups](#groups)), and is Ungroup for a group. **Points** opens a pop-over with what
  [Points](#points) has, for one path; for another shape, Convert to Path;
  for two open paths, Join Paths. A button that can't act is dimmed, and
  its help says what it needs.
- **The clip's shapes** (`ShapeList`), on the left, the one in front at the
  top as in Illustrator's Layers panel (the effects panel, whose stack is
  worked through from the top, has them the other way up). Each has its
  Combine choice, but for the one at the back, and an eye. A click picks
  one, Command-click adds one, Shift-click picks up to one, a
  double-click renames it, and a click under them picks none, as one
  beside the shapes in the browser does. Dragging a row moves those picked in
  front of others or behind them. The right-click menu has everything else.
- **The settings** of the shape picked last, as the effects panel has
  them, with their keyframes under the designer's one timeline
  ([timeline.md](timeline.md#in-the-designers)). The control column has
  room for a gradient's stops and colors, larger than in the inspector.
  With nothing picked, the timeline stays where it is, to the right of the
  list (`DesignerIdleSettings`).

The commands are the same (`ShapeDesignActions`) from the toolbar, the
right-click menu, the **Shape** menu, which stands in the Design menu's
place in the menu bar while the designer is open, and the keys:

| Keys | Does |
| --- | --- |
| ⌘] / ⌘[ | Bring Forward, Send Backward |
| ⇧⌘] / ⇧⌘[ | Bring to Front, Send to Back |
| ↑ / ↓ | In the list, pick the shape in front or behind; with ⌥ move the one picked, with ⇧⌥ all the way |
| ⌘X / ⌘C / ⌘V / ⌘D | Cut, copy, paste in front of those picked, duplicate |
| Delete | Delete the shapes picked, or the keyframes or the control picked in the settings |
| ⌘G / ⇧⌘G | Group the shapes picked; ungroup, or take some out of their group |
| ⌘A | Pick every shape; with the viewer active and a path picked, its points |
| P / ⇧S | The pen, the Shape tool; again for the arrow |

They are heard whichever part of the card or the viewer was clicked last.
Paste takes the shapes of a shape clip copied on the timeline too.

**On the picture**, a click on a shape picks it, the one in front first,
and a Shift-click adds it to those picked or takes it out
(`[Effect].shape(at:)`). A click on an empty part of the picture, with the
arrow, picks none: then neither settings nor handles show until one is
picked again. The others picked have a thin outline, and the
one with the settings has the handles. Its Position handle, dragged or
nudged, takes the others along (`TimelineClip.movingShapes`), but for one
whose Position a Keyframing effect writes; a Path has that handle only
while others are picked with it. The other handles change one shape.

**Text** is an object among the shapes: the Text button adds one in front,
and with one picked the settings have its words and font, as the Text
Designer does. Its letters' outlines join shapes as any outline does, and
it stays text to edit. What animates its letters goes where it goes
(`[Effect].shapeBlock`). A text clip opens here too, from its menu, though
one made from the browser opens in the Text Designer.

Drawings from SVG files are not in the list: they can't be combined.

The project's other shapes are at hand in the browser, which keeps working
beside the designer: a double-click on one puts a copy in the design
([browser.md](browser.md), "Shapes").

## Drawing shapes

The **Shape** tool (Shift-S, in the viewer's rail) draws a Rectangle,
Ellipse, Polygon or Star by dragging from corner to corner. Which one is
picked beside the tools while it is.

| | |
| --- | --- |
| Shift | Keeps it as wide as it is high, as a Polygon or Star always is |
| Option | Draws it from its middle out |
| Command | Lifts snapping, as in every drag |
| Return | Adds one in the middle of the frame and picks the arrow, to move and size it with the arrow keys: the way without a drag |
| Escape | Drops the drag; with none, back to the arrow |

It goes where the pen's path would (`ShapeDrawing.aim`): in the shape clip
picked, in front of the shapes it has, or in a new shape clip, where any
new object goes ([graphic-layers.md](graphic-layers.md)).
Drawing one is one undo step and leaves it picked. Its numbers are whole
pixels, and allow for a Transform below it that moves the picture.

## Guides

With Snapping on, a drag in the viewer catches on the other shapes, of its
own clip and of other shape clips, as well as on the frame, the guides and
the other layers' pictures ([viewer-handles.md](viewer-handles.md#snapping)):

- each shape's **center**, its corners, its **edges** and the lines
  through its middle;
- the **points** of a Path, Polygon or Star;
- for a point of a path, and for the pen, that path's other points, and
  the level and upright lines through them.

The line it caught on is drawn, with the name of what it belongs to
(`ShapeSnapTargets`).

## Points

With a Path picked, by the arrow in the viewer
([pen-tool.md](pen-tool.md) has what a single point does):

- **Picking.** A drag from beside the path goes round its points and picks
  those inside; with Command they join the ones picked already. Command-A
  picks them all.
- **Their box.** Two or more picked get a dashed box
  (`PathPointBoxHandles`). A corner scales them from the corner across,
  with Shift alike both ways and with Option from their middle; the round handle over it turns them about
  their middle, with Shift by 15°. Tangents go along. Tab reaches the
  box's two values, which the arrows change by a percent and a degree.

The edits below work on those points too (`PathEditing.swift`):

| Edit | What it does |
| --- | --- |
| Align | Left, centers, right, top, middles or bottom, to the picked points' own box |
| Space | Evenly between the two farthest apart, across or down |
| Round Corners | Makes two points and an arc of a corner straight on both sides, by a radius, up to half of its shorter side |
| Cut | Opens a closed path at a point, or makes two paths of an open one |
| Join | Two open paths into one, at their nearest ends; closed if both pairs meet |

On an animated path, aligning, spacing, scaling and turning change the
keyframe at the playhead, or make one. Rounding and cutting change how many
points there are, so they act on every keyframe. A path with keyframes
can't be joined, since the other's would have to come at the same times.

## Combining

A Rectangle, Ellipse, Polygon, Star, closed Path or Text has a **Combine**
setting that joins it to the shapes right behind it in its clip,
which the effects panel lists above it:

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
  The outline made is kept (`FlattenedOutlines`), so frames where none of
  the shapes changes draw it like any other path, without working it out
  again; there is nothing to render or to keep up to date.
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

- **Text** joined to others is one outline with them: colors of single
  letters give way to the first shape's fill and stroke.

`[Effect].shapeRuns` says which shapes go together, and `drawnOutlines`
what is drawn. SVG drawings, which paint their parts in colors of their
own, can't be combined.

### Groups

Shapes picked together can be made a **group** (⌘G). They stay shapes of
their own, each with its fill, stroke and keyframes, and what is done to
the group is done to each:

- **A shape in front cuts all of them.** With Combine set to Subtract or
  Intersect it is cut out of each shape of the group, or keeps each to
  itself, and they keep their own colors. Several can. To set it up, pick the
  group by its row and the shape in front of it, and press Subtract. Unite
  and Exclude would need one fill for all, so they don't work on a group.
- **In the list** a group has a row over its shapes. A click picks them all,
  a double-click renames it, its arrow folds them away and its eye hides
  them or shows them all. A row dragged under the group's row, or between
  two of its shapes, goes into it.
- **On the picture** a click on one of its shapes picks the group, and a
  second click that shape alone.
- **Arrange** passes a group as one shape. A shape of it goes by one, and
  leaves it past its end.
- **Copies** of a whole group are another group; one shape copied is in
  none where it is pasted.
- **Ungroup** (⇧⌘G) leaves the shapes where they are. With only some of a
  group picked it takes those out, to right in front of it and of what
  cuts it.
- **Combining inside** one works as anywhere. The first shape of a group
  never joins what is behind the group.
- **Merge** on a group that is cut makes a path of what is left of each
  shape, in the group still.
- **What cuts a group** draws nothing itself, not even while the group is
  hidden.

An open path in a group isn't cut, having no inside. Groups don't hold
other groups: grouping shapes of one takes them out of it. So a group and
what cuts it can't be grouped until they are merged or separated, but
picked together they move together.

A group is a mark on its shapes (`Effect.shapeGroup`), which are next to
each other in the clip's list of effects, and not an effect that holds
them: whatever finds or walks effects needs to know nothing of it. Where
shapes are moved, added or pasted, `settleShapeGroups` says which group
they are in. In the project file it is `shapeGroup`, an `id` and a `name`
on each shape.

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
