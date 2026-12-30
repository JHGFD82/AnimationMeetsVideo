# Animating a mask's path

Status: **built**, not yet tried in the running app. A path's keyframes can
each have the points they need: points are added, removed and redrawn while
it animates, and it blends without a jump. The whole mask can be moved,
sized and turned by numbers, which the Keyframe Designer drives. How paths
are drawn is in [pen-tool.md](pen-tool.md).

All of it is for a **Path** (a shape) and the Path of a Subject Mask too,
but for Position, Scale and Rotation, which are Path Mask's.

## Moving the whole mask

The designer's methods (Audio Keys, Beat Keys, Wiggler and the rest) write
one number, or a few, over time. A path is dozens that mean something only
together, so driving "the path" would shred the shape, and it isn't
drivable (`EffectControl.isDrivable`). What is usually wanted is to move or
size the **whole mask** with the music, so Path Mask has:

- **Position**, **Scale** (linked, as a Transform's) and **Rotation**, over
  the path's own keyframes, about the middle of the box round its outline
  at that moment (`MaskPlacement`).
- **Keyframe Designer…** on the Path row, and a double-click on its name,
  which open the designer on Scale. A mask from before these controls gets
  its Scale there; Add Control has the others.

The handles, the pen and Trace work on the mask where it is shown. Moving a
point moves the middle, and would take the other points along on a sized or
turned mask, so an edit is settled: the path is shifted to show where the
edit put it (`MaskPlacement.settled`). An edit of every keyframe settles
the playhead's.

They count as where a mask is, not as its shape, so Redraw and Blend to
Next in the Mask Designer leave them alone (`Effect.isMaskShape`).

## Points

Between two keyframes each point goes to the **same** point on the next,
by ID rather than by number. One that the other keyframe doesn't have goes
to its **counterpart**, a place on the other's outline: between the same
two neighbors, as far along between them. The outline is split there
without changing shape (`PathBlend`). So each keyframe shows what was
drawn there, an added point grows out of the outline and a removed one
melts into it. The ends of open paths are each other's.

| | |
| --- | --- |
| **Add** a point | On every keyframe, on its outline: it changes no shape, and is there to move at each. |
| **Remove** a point (⌫, or a click with the pen) | From the keyframe at the playhead only, made there if there is none. A keyframe keeps two. |
| **⌥⌫**, or Remove Point from All Keyframes | From every keyframe. |
| **Trace, Lasso**, or a mask drawn over | Matched to the keyframe before by its shape. |
| Round Corners, Cut at Point | On every keyframe, at the same points; one without them gets them first. |

While a path is being drawn, its points are every keyframe's.

A trace still makes a **Hold** keyframe, as animation does. Blend to Next,
or letting the hold go, now blends it where it used to jump.

Between keyframes the pen and the arrow show the points of both, and an
edit there makes a keyframe with all of them.

### Matching by shape

A new outline shares no points with the one before (`PathMatcher`). It is
taken the same way round; the two are laid over each other, at one size and
turned to fit; and the pairs are chosen that keep the order round both and
cost least, in distance and in corners paired with smooth points. One with
none near enough is left alone, and gets a counterpart.

Measured on the masks of a real project (22 outlines, each redrawn with
other points from another place, sized unevenly and turned by 6° and 20°):
halfway, the blend was off the true shape by 1.2% of the mask's size at the
median and 4.9% at the 90th percentile; the worst, 13%, was a mask of 9
points redrawn with 12. Traces of a character turning its head haven't been
looked at.

### Show Matches

In the pen's Tool Options. On a keyframe with one before it, the outline
before is drawn fainter, with a dashed line from each point to where it
comes from.

- **Drag a line's end** onto another point there to pair the two. The rest
  are matched again round it and the pairs made by hand before; one of
  those that would cross it is let go.
- **[ and ]** pair the point picked with the one before or after its match;
  VoiceOver has Match with Previous Point and Match with Next Point, and
  reads where each point comes from.
- An end that lies under one of the path's own points is the point's to
  drag; use the keys.

A pair is a shared ID, with nothing more to save. Which were made by hand
is kept only until the project is closed, or pairs are made on another
keyframe. The keyframes after take the new IDs too, and go on as they were.

## How it is kept

- `ComponentValue.points` (`PathPoints`) says which a keyframe's points
  are, so it goes along with the keyframe through moves, copies and undo.
  - **None**: the keyframe is gone to by number from the one before, as
    every path was. Paths whose keyframes have as many points stay so until
    one is edited to differ, and give the numbers they gave.
  - **IDs**, one for each point.
  - **An empty list**: matched to the keyframe before by shape, worked out
    where it blends. A mask traced drawing by drawing costs nothing more.
- The first edit that needs IDs gives them to every keyframe
  (`EffectControl.namePoints`), as they were matched until then.
- A pair of keyframes is matched once and kept (`PathBlendCache`), since
  blending is done for every frame.
- **Joins** ([pattern-designer.md](pattern-designer.md)) go by one list of
  points for all keyframes (`pointIDs`). So a path with a Join keeps one
  list, and removing a point there removes it from every keyframe; and a
  path whose keyframes have points of their own can catch on a layout but
  isn't joined to it, nor another path to it.

### Saving

Each keyframe of a Path control may have `points`, its list; left out where
it has none. The format version stays, and an older version of the app
refuses a project with them, or with Position, Scale or Rotation on a Path
Mask, as it does any key or control it doesn't know.

A project from before that **jumped**, between keyframes with different
numbers of points, is loaded with a Hold there, so a finished edit looks as
it did (`holdJumps`). A mask's outline drawn the other way round is turned
as it loads; a shape's isn't, since its stroke's dashes follow it.

## Not built

Driving the *change of shape* (halfway between two shapes on the beat), as
one number that says how far along its keyframes a path is. It has to say
what becomes of the keyframes' own times.

## Tests

`PathKeyframesTests`: each keyframe shows what was drawn there; no jump
over a thousand steps; counterparts change no outline; the same shape from
another first point, or the other way round, stands still; equal counts
give the numbers they gave; adding, removing and pairing; old jumps held;
edits on a sized and turned mask. `ProjectStoreTests` saves and loads them,
and the `pathMatches` snapshot shows the lines. The drag of a line's end
and the keys have no test with real events.
