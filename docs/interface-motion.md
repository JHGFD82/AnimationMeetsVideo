# Interface motion

Status: **the stage is built**, and tested in the whole editor with real
clicks, but nobody has watched it on a screen yet: its timing and feel are
still to be judged. Each move below says whether it is built.

Short moves that show what a change did to the window: which way a tab
went, which clip a timeline was opened from, where a clip added from the
browser landed. They follow the rules in `Design.Motion`: nothing moves
that the person didn't cause, and nothing waits for a move to end.

## The moves

| Move | Shows |
| --- | --- |
| Panels turn | Which way a tab is from the one before, in the browser and the Effects Library |
| Timelines open | Which clip a nested timeline or pattern was gone into from, and back out to |
| Clips fly | Where a clip added from the browser without a drag went |
| Clips lean | That a dragged clip is picked up, and which way it goes |

## Rules

- **Under a third of a second** (`Design.Motion.stageDuration`).
- **The change comes first.** What moves is a picture over an interface
  that has already changed, so clicks, keys and VoiceOver are never held
  up.
- **Off with Reduce Motion**, and with **Show where things go** off in
  Settings, under Layout (`Design.Motion.allowsMoves`). The change is
  then there at once.
- **Only for what was asked by hand.** What the app does by itself
  (opening a tab to reveal something, undo) doesn't move.

## The stage

`MotionStage`, one for each editor window and in its environment, shows
the first three. Its view lies over the editor and under the designers'
cards, and takes no clicks. A move goes like this:

1. The action takes a **picture** of the part that will change
   (`picture(of:)`, AppKit's `cacheDisplay`) and begins a move with it
   (`begin(in:)`), so the window looks as it did.
2. It makes the change, which SwiftUI draws under the picture.
3. After that update (`afterUpdate`) it takes a picture of what is there
   now, and Core Animation moves the two (`StageMove.run`, `glide`).
4. The move ends, and the interface is there as it is.

A move that never gets to its end goes by itself after 1.5 seconds, so a
picture can't be left over the window.

Pictures rather than the views themselves, for two reasons. The system's
render server moves layers on its own, so a move stays smooth while the
main thread builds a timeline or loads thumbnails. And SwiftUI's
`rotation3DEffect` on a panel would turn lists, fields and scroll views
that are AppKit's underneath.

`TimelineView` tells the stage where its clips are (`clipPlace`), from
the frames it keeps for drags (`TimelineGeometryStore`). A clip scrolled
out of view has a landing at the side it is on (`ClipPlace.landing`).

## Panels turn

**Planned.**

## Timelines open

**Planned.**

## Clips fly

**Planned.**

## Clips lean

**Built**, and tested: a clip dragged with real events leans the way it
goes and ends upright where it should (`ClipBlockInteractionTests`).

A clip moved along the timeline leans into the move, its top ahead of its
foot, by the pointer's speed: some 7 points over a 40-point clip dragged
at 400 points a second, and 14 at the most. It stands upright again when
the pointer rests, when its edge snaps, and when it is let go.

Media dragged out of the browser or the clip bin leans too: the picture
under the pointer, and over a layer the clip drawn where it would land.

- This one isn't on the stage: the block is drawn leaning as it is
  dragged, by a transform (`ClipLean`). It follows the same setting.
- It is a slant. It was a turn in depth to begin with, which couldn't be
  seen: a clip is so low that its near edge grew by a point or two.
- Every clip has that transform all the time, as leaving it off until a
  drag would make the block anew and end the drag. So it is the one that
  raises a clip picked up, and not one more: as one more it made a zoom
  with 1,200 clips in view take about a quarter longer on CI's Macs.
- It leans about its middle, so its edges are as far out at the top as
  they are in at the foot, 7 points at most. Where it lands is shown as
  before, by the snap line and the timecode over the pointer, and snapped
  it is upright.
- Of clips moved together only the one under the pointer leans.
- A drag the system draws says nothing of its speed, and its picture
  can't be animated: `DragLean` works out both, and the picture is drawn
  again at each whole degree.
- Shapes, generators and timelines dragged by their names don't lean.

## What it costs

- **The pictures** are the main thread's: the part of the window is
  drawn once for each. How long that takes hasn't been measured on a
  laptop.
- **The move** is a few textured layers, for the render server and the
  GPU. A 400 × 900 point panel at 2x is 5.5 MB a picture, held only while
  it moves.
- **Building what the change shows** is as it was without the move, and
  is the larger part: a move starts after it.

## Trying it

`MotionStageTests` and `ClipPlaceTests` run with the suite. With
`SNAPSHOT_DIR` set, the moves' suites also write pictures of them partway,
drawn by `CARenderer` (`LayerPictures`), since `CALayer.render(in:)`
leaves out turns in depth.

Each move has a suite that starts it in the whole editor with real clicks
or keys (`MovingEditor`, with `UI_EVENTS=1`). CI's Macs have Reduce
Motion on, so the harness turns the stage's moves on itself: a test of a
move that doesn't is a test without it.
