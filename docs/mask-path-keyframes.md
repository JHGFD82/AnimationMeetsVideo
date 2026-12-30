# Animating a mask's path

Status: **planned**; nothing here is built. It covers why the Keyframe
Designer isn't offered on a mask's path, and how points could be added,
removed and redrawn while the path is animating, without the mask jumping.
How paths work today is in [pen-tool.md](pen-tool.md).

## Why the Keyframe Designer isn't there

The designer's methods (Audio Keys, Beat Keys, Wiggler and the rest) write
one number, or a few, over time: up with the bass, to 40 on the beat. A
path is dozens of numbers that mean something only together: six for each
point, its place and two tangents. Driving "the path" would push each of
them about on its own and shred the shape, and its graph would be a tangle
of lines. So paths, curves, choices and gradients aren't offered
(`EffectControl.isDrivable`). It is on purpose, but it is a gap: the reason
to open the designer on a mask is usually to make the **whole mask** move,
grow or change with the music, and that has no number to drive.

Feather, Expand and Amount on a Path Mask are numbers, and can be driven
today.

## What happens with points today

- A path is one value, keyframed whole. Between two keyframes with as many
  points, each point goes straight to its counterpart, by number: first to
  first, second to second (`FreePath.blend`).
- **Adding** a point adds it to every keyframe, on the outline, so no
  keyframe's shape changes. That already avoids most of the trouble other
  programs have.
- **Removing** a point removes it from every keyframe, which changes the
  shape of each: tidying the mask at one keyframe spoils the others.
- **Redrawing or tracing** the shape at a later keyframe gives it another
  number of points. The earlier shape then **holds and jumps** to the later
  one. This is the worst of it for anime, where a character changes pose
  and a fresh trace is quicker than moving forty points.
- With as many points but another first point, or drawn the other way
  round, the mask turns inside out on the way.

## The plan

### Each point is itself, not a number

Each keyframe keeps its own list of points, and each point has an identity
that lasts from keyframe to keyframe. Two keyframes are matched by who their
points are, rather than by counting from the first.

Where a point is on one keyframe and not on the next, its counterpart is
worked out: a place on the next one's outline between the same two
neighbors, as far along between them. The outline is split there without
changing its shape (de Casteljau, `FreePath.split`). So:

- each keyframe shows exactly the shape drawn there, always;
- between them every point has somewhere to go, so nothing jumps;
- an added point grows out of the outline, and a removed one melts into it.

The counterparts are worked out while blending and never saved or shown as
points. The match between two keyframes is worked out once for each pair
and kept, since blending is done for every frame.

### Adding and removing

| | Today | Planned |
| --- | --- | --- |
| Add a point | On every keyframe | The same: it changes no shape, and is there to move at each |
| Remove a point | From every keyframe | **From the keyframe at the playhead only** (made there if there is none); Option-Delete removes it from all |
| Trace, Lasso or draw over | Jumps between them | Matched to the keyframe before, and blends |

Removing at one keyframe is the change to what an existing key does, and so
the one to be sure of before building it.

### Matching a shape drawn afresh

A new trace shares no points with the one before, so they are matched by
shape: both outlines are taken the same way round, moved and scaled over
each other, and the pairing is chosen that keeps the order around the
outline and costs least in distance and in corners paired with smooth
points. Points left over get counterparts as above.

It will sometimes be wrong: an arm that comes out from behind a body has
nothing to match. So the match can be seen and corrected: **Show Matches**
in Tool Options draws a line from each point to its place on the keyframe
before, and dragging the end of a line onto another point pairs those. The
other pairs are worked out again around the ones set by hand.

### Moving the whole mask, from the designer

Path Mask gets **Position**, **Scale** and **Rotation**, about the middle
of the path, over the path's own keyframes. They are plain numbers, so the
Keyframe Designer, the graph editor and expressions work on them with
nothing new: a mask that pulses on the beat, or shakes with the snare. The
item is then offered on the Path row too, and opens on Scale.

Driving the *change of shape* (halfway between two shapes on the beat) could
follow, as one number that says how far along its keyframes a path is. It
isn't in the steps, since it has to say what becomes of the keyframes' own
times.

## Saving

- `points` on a path control is one list of IDs for all its keyframes, and
  is there only once a Join is made. Each keyframe's value would have a list
  of its own, written only when it differs from the control's, so projects
  with equal counts are saved as they are now.
- A path without IDs gets them when it is loaded, by number: point for
  point where the counts agree, so **an old project blends as it did**.
  Where they differ it would begin to blend where it jumped, which changes
  a finished edit. Such a stretch is therefore loaded as a Hold keyframe,
  and releasing the hold blends it.
- Pairs set by hand are kept as shared IDs, with nothing more to save.
- An older version refuses a project with lists on keyframes, as it does
  any key it doesn't know.

## What it touches

- `FreePath.blend`, `EffectControl.pathValues`, `mapPath` and
  `followPoints`, and Path (shapes) with Path Mask, since both use them.
- Joins and patterns (`PatternJoin`, `PatternOtherPaths`) go by the
  control's one list of IDs. A joined point has to be on every keyframe, so
  removing one from a single keyframe would let its Join go, and say so.
- What draws the points between keyframes: the pen and the arrow show the
  matched points there, and moving one makes a keyframe with all of them.
- Copy and paste of keyframes, and scripts that set a path by its numbers.

## Steps

Each could ship alone, in this order:

1. **Position, Scale and Rotation on Path Mask**, and the designer offered
   from the Path row. Small, and answers the first question.
2. **Lists of points for each keyframe**, matched by ID with counterparts,
   and saving. Nothing new to see, but everything rests on it.
3. **Remove at one keyframe**, with Option for all.
4. **Matching by shape** for traces and new drawings.
5. **Show Matches**, and pairing by hand.

## Tests

- At each keyframe the outline drawn is the one set, to a hundredth of a
  pixel, however many points its neighbors have.
- Over a thousand steps between two keyframes no part of the outline moves
  farther in one step than its share of the way, so there are no jumps.
- A counterpart changes no outline: before and after a split they enclose
  the same.
- The same shape from another first point, and drawn the other way round,
  matches itself and stands still.
- An old project with equal counts gives the same numbers at every frame.
- Traces of a real character over a turn of the head, looked at by eye;
  how often the match needs a hand decides whether step 4 is good enough.

## To decide

1. Whether **Delete** removes a point at the playhead's keyframe only, with
   Option for all (recommended), or stays as it is with Option for one.
2. Whether shapes drawn with the pen get all of this too (recommended: they
   are the same path), or masks alone.
